import SwiftUI
import PhotosUI
import MailCore

struct MobileSettingsView: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("defaultAccount") private var defaultAccount = ""
    @AppStorage("syncInterval") private var interval = 120
    @AppStorage("undoSendDelay") private var undoDelay = 10
    @AppStorage("notificationsEnabled") private var notifications = false
    @AppStorage("notificationPreview") private var previews = false
    @AppStorage("blockRemoteImages") private var blockImages = true
    @AppStorage("senderDomainIcons") private var icons = true
    @AppStorage("trustedImageDomains") private var trusted = "[]"
    @AppStorage("aiEnabled") private var aiEnabled = true
    @AppStorage("aiClassification") private var classify = false
    @AppStorage("aiActionItems") private var actionItems = true
    @AppStorage("aiLanguage") private var language = "Original language"
    @AppStorage("googleIOSClientID") private var googleID = ""
    @AppStorage("microsoftIOSClientID") private var microsoftID = ""
    @AppStorage("microsoftIOSRedirectURI") private var microsoftRedirect = "mailclient-ios://oauth"
    @State private var removal: Account?
    @State private var error: String?
    var body: some View {
        Form {
            Section("Accounts") {
                ForEach(store.accounts) { account in
                    NavigationLink { MobileAccountSetup(existing: account) } label: { HStack { MobileAvatar(sender: account.email, account: account); Text(account.email) } }
                        .swipeActions { Button("Remove", role: .destructive) { removal = account } }
                }
                NavigationLink("Add Account") { MobileAccountSetup() }
            }
            Section("General") {
                Picker("Default Account", selection: $defaultAccount) { Text("First account").tag(""); ForEach(store.accounts) { Text($0.email).tag($0.id) } }
                Picker("Refresh interval", selection: $interval) { Text("Every minute").tag(60); Text("Every 2 minutes").tag(120); Text("Every 5 minutes").tag(300) }
                Text("Mail synchronizes while open. iOS controls background execution; this local-only app does not provide server push notifications.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") { Picker("Appearance", selection: $appearance) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") } }
            Section("Composing") { Picker("Undo Send delay", selection: $undoDelay) { Text("Off").tag(0); Text("5 seconds").tag(5); Text("10 seconds").tag(10); Text("20 seconds").tag(20) }; NavigationLink("Signatures") { MobileSignatureList() }; Button("Enable Contact Suggestions") { Task { let contacts = ContactSuggestions(); await contacts.request(); if let failure = contacts.error { error = failure } } } }
            Section("Notifications") { Toggle("Enable Notifications", isOn: $notifications).onChange(of: notifications) { _, value in if value { Task { do { try await NotificationService.shared.requestPermission() } catch { self.error = error.localizedDescription } } } }; Toggle("Show Message Subjects", isOn: $previews) }
            Section("Privacy") {
                Toggle("Block Remote Images", isOn: $blockImages)
                Toggle("Sender Domain Logos", isOn: $icons).onChange(of: icons) { _, enabled in if !enabled { Task { await SenderImageStore.shared.clear() } } }
                Text("Logos use system DNS and HTTPS. Hosts learn your IP address. Published BIMI artwork does not verify sender identity.").font(.caption).foregroundStyle(.secondary)
                ForEach(RemoteImageTrust(serialized: trusted).domains.sorted(), id: \.self) { domain in HStack { Text(domain); Spacer(); Button("Revoke") { var value = RemoteImageTrust(serialized: trusted); value.revoke(domain); trusted = value.serialized } } }
                Button("Clear Downloaded Bodies") { Task { do { try await store.repository?.clearBodyCache() } catch { self.error = error.localizedDescription } } }
            }
            Section("Apple Intelligence") {
                Toggle("Enable AI Features", isOn: $aiEnabled); Text(store.ai.availability.description).font(.caption)
                Toggle("Classify Viewed Messages", isOn: $classify); Toggle("Extract Action Items", isOn: $actionItems)
                Picker("Output Language", selection: $language) { ForEach(["Original language", "English", "German", "French", "Spanish"], id: \.self) { Text($0) } }
                Button("Clear AI Cache") { Task { do { try await store.ai.service?.clearCache() } catch { self.error = error.localizedDescription } } }
                Button("Clear Assistant Conversation") { store.ai.clearConversation() }
            }
            Section("Advanced — OAuth") {
                TextField("Google iOS Client ID", text: $googleID).textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("Create a Google iOS OAuth client with this build’s bundle ID. Supply GOOGLE_IOS_CLIENT_ID when building so its reversed callback scheme is registered. Do not use your Mac’s Desktop client or secret.").font(.caption).foregroundStyle(.secondary)
                LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "")
                TextField("Microsoft Native Client ID", text: $microsoftID).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Microsoft Redirect URI", text: $microsoftRedirect).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if !store.pending.isEmpty { Section("Pending Changes") { ForEach(store.pending) { item in VStack(alignment: .leading) { Text("UID \(item.uid)").font(.caption); if let error = item.error { Text(error).font(.caption) }; HStack { Button("Retry") { Task { try? await store.repository?.retryOperation(item.id); await store.synchronize() } }; Button("Cancel Local Change") { Task { try? await store.repository?.cancelOperation(item.id); await store.reload() } } } } } } }
            if !store.sentCopies.isEmpty { Section("Pending Sent Copies") { ForEach(store.sentCopies) { copy in VStack(alignment: .leading) { Text((try? copy.draft.subject) ?? "Sent Message"); if let error = copy.error { Text(error).font(.caption) }; Button("Retry Saving Copy") { Task { try? await store.repository?.retrySentCopy(copy.id); await store.synchronize() } } } } } }
            if !store.syncErrors.isEmpty { Section("Synchronization Details") { ForEach(store.syncErrors, id: \.self) { Text($0).font(.caption).textSelection(.enabled) } } }
        }.navigationTitle("Settings").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await store.ai.refreshAvailability() }
            .confirmationDialog("Remove this account and its local data?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) { Button("Remove Account", role: .destructive) { if let account = removal { Task { do { try await store.removeAccount(account) } catch { self.error = error.localizedDescription } }; removal = nil } } }
            .alert("Mail", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") { error = nil } } message: { Text(error ?? "") }
    }
}
struct MobileSignatureList: View {
    @Environment(MailStore.self) private var store
    var body: some View {
        List {
            ForEach(store.accounts) { account in
                Section(account.email) {
                    ForEach(store.signatures.filter { $0.accountID == account.id }) { signature in NavigationLink(signature.name) { MobileSignatureEditor(signature: signature) }.swipeActions { Button("Delete", role: .destructive) { Task { try? await store.repository?.deleteSignature(signature.id); try? await store.refreshMetadata() } } } }
                    NavigationLink("New Signature") { MobileSignatureEditor(signature: Signature(accountID: account.id, name: "Signature", text: "")) }
                }
            }
        }.navigationTitle("Signatures")
    }
}
struct MobileSignatureEditor: View {
    @State var signature: Signature
    @State private var profile = SignatureProfile()
    @State private var photo: PhotosPickerItem?
    @State private var useDefault = false
    @State private var error: String?
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            TextField("Signature Name", text: $signature.name)
            Picker("Style", selection: $profile.style) { Text("Compact").tag("compact"); Text("Professional").tag("professional") }
            TextField("Name", text: $profile.fullName); TextField("Title", text: $profile.title); TextField("Company", text: $profile.company)
            TextField("Phone", text: $profile.phone).keyboardType(.phonePad); TextField("Email", text: $profile.email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
            TextField("Website", text: $profile.website).keyboardType(.URL).textInputAutocapitalization(.never); TextField("LinkedIn", text: $profile.linkedIn).keyboardType(.URL).textInputAutocapitalization(.never)
            TextField("Address", text: $profile.address); TextField("Closing", text: $profile.closing)
            PhotosPicker("Signature Photo", selection: $photo, matching: .images)
            if let data = profile.imagePNG, let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit().frame(height: 80); Button("Remove Photo") { profile.imagePNG = nil } }
            Toggle("Default for this account", isOn: $useDefault)
            Section("Preview") { if profile.style == "professional" { ScrollView(.horizontal) { SignatureCardView(profile: profile) } } else { Text(profile.text).textSelection(.enabled) } }
            if let error { Text(error).foregroundStyle(.red) }
        }.navigationTitle("Signature").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") {
            signature.profile = profile; signature.text = profile.text
            Task { do { try await store.repository?.saveSignature(signature); if useDefault { UserDefaults.standard.set(signature.id, forKey: "defaultSignature.\(signature.accountID)") } else if UserDefaults.standard.string(forKey: "defaultSignature.\(signature.accountID)") == signature.id { UserDefaults.standard.removeObject(forKey: "defaultSignature.\(signature.accountID)") }; try await store.refreshMetadata(); dismiss() } catch { self.error = error.localizedDescription } }
        } } }
        .onAppear { profile = signature.profile ?? SignatureProfile(); if signature.profile == nil { profile.closing = signature.text }; useDefault = UserDefaults.standard.string(forKey: "defaultSignature.\(signature.accountID)") == signature.id }
        .onChange(of: photo) { _, photo in Task { do { if let data = try await photo?.loadTransferable(type: Data.self), data.count < 10_000_000, let image = UIImage(data: data) { let renderer = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)); profile.imagePNG = renderer.image { _ in image.draw(in: CGRect(x: 0, y: 0, width: 128, height: 128)) }.pngData() } } catch { self.error = error.localizedDescription } } }
    }
}
