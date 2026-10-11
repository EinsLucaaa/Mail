import SwiftUI
import MailCore
import UniformTypeIdentifiers
struct SettingsView: View {
    @Environment(MailStore.self) private var store
    @State private var section = "General"
    let sections: [(String, String)] = [("General", "gear"), ("Accounts", "person.crop.circle"), ("Appearance", "paintbrush"), ("Composing", "square.and.pencil"), ("Signatures", "signature"), ("Notifications", "bell"), ("Privacy", "hand.raised"), ("Keyboard Shortcuts", "keyboard"), ("AI", "apple.intelligence"), ("Advanced", "slider.horizontal.3")]
    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Settings").font(.system(size: 24, weight: .semibold)).tracking(-0.6).padding(.horizontal, 18).padding(.top, 24)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(sections, id: \.0) { item in
                            Button { section = item.0 } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: item.1).font(.system(size: 15)).frame(width: 22)
                                    Text(LocalizedStringKey(item.0)).lineLimit(1).font(.system(size: 13, weight: section == item.0 ? .semibold : .regular))
                                    Spacer()
                                    if section == item.0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) }
                                }.padding(.horizontal, 12).padding(.vertical, 10)
                                    .background(section == item.0 ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
                            }.buttonStyle(.plain).accessibilityAddTraits(section == item.0 ? .isSelected : [])
                        }
                    }.padding(.horizontal, 10)
                }
            }.mailContentInsets().background(Color(nsColor: .textBackgroundColor)).navigationSplitViewColumnWidth(min: 240, ideal: 240, max: 280)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: sections.first { $0.0 == section }?.1 ?? "gear").font(.system(size: 24, weight: .light)).frame(width: 48, height: 48).glassEffect(.regular, in: .rect(cornerRadius: 14))
                    Text(LocalizedStringKey(section)).font(.system(size: 27, weight: .semibold)).tracking(-0.6)
                    Spacer()
                }.padding(24)
            Group {
                switch section {
                case "AI": AISettingsView()
                case "General": GeneralSettings()
                case "Accounts": AccountsSettings()
                case "Appearance": AppearanceSettings()
                case "Composing": ComposingSettings()
                case "Signatures": SignaturesSettings()
                case "Notifications": NotificationSettings()
                case "Privacy": PrivacySettings()
                case "Keyboard Shortcuts": ShortcutSettings()
                default: AdvancedSettings()
                }
            }.scrollContentBackground(.hidden)
            }.mailContentInsets().background(Color(nsColor: .textBackgroundColor))
        }.toolbar(removing: .sidebarToggle).navigationTitle(String(localized: "Settings")).frame(minWidth: 760, idealWidth: 820, minHeight: 560, idealHeight: 650).task { await store.start() }
    }
}
struct GeneralSettings: View {
    @Environment(MailStore.self) private var store
    @AppStorage("defaultAccount") private var defaultAccount = ""
    @AppStorage("syncInterval") private var syncInterval = 120
    @AppStorage("syncOnLaunch") private var syncOnLaunch = true
    @State private var error: String?
    var body: some View {
        Form {
            Picker("Default Account", selection: $defaultAccount) { Text("First Account").tag(""); ForEach(store.accounts) { Text($0.email).tag($0.id) } }
            Picker("Check for New Mail", selection: $syncInterval) { Text("Every 30 Seconds").tag(30); Text("Every 2 Minutes").tag(120); Text("Every 5 Minutes").tag(300); Text("Every 15 Minutes").tag(900) }
            Toggle("Synchronize on Launch", isOn: $syncOnLaunch)
            Button("Make Mail the Default Email Application…") {
                if let bundle = Bundle.main.bundleIdentifier { NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") { failure in if let failure { Task { @MainActor in error = failure.localizedDescription } } }; _ = bundle }
            }
            if let error { Text(error).foregroundStyle(.red) }
            Text("Mail runs locally. IDLE watches the Inbox while periodic checks synchronize all mailboxes.").font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped)
    }
}
struct AccountsSettings: View {
    @Environment(MailStore.self) private var store
    @State private var editing: Account?
    @State private var adding = false
    @State private var removing: Account?
    var body: some View {
        Form {
            ForEach(store.accounts) { account in
                Section(account.name.isEmpty ? account.email : account.name) {
                    LabeledContent("Email", value: account.email)
                    LabeledContent("IMAP", value: "\(account.imapHost):\(account.imapPort)")
                    LabeledContent("SMTP", value: "\(account.smtpHost):\(account.smtpPort)")
                    HStack { Button("Edit…") { editing = account }; Spacer(); Button("Remove Account…", role: .destructive) { removing = account } }
                }
            }
            Button("Add Account…", systemImage: "plus") { adding = true }
        }.formStyle(.grouped)
        .sheet(item: $editing) { account in AccountSetupView(existing: account).environment(store) }
        .sheet(isPresented: $adding) { AccountSetupView().environment(store) }
        .confirmationDialog("Remove this account and its local mail, drafts, and pending changes?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove Account", role: .destructive) { if let account = removing { Task { do { try await store.removeAccount(account) } catch { store.error = error.localizedDescription } } }; removing = nil }
        } message: { Text("Mail on the server is retained.") }
    }
}
struct AppearanceSettings: View {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("conversationGrouping") private var grouping = true
    @AppStorage("groupByDate") private var dates = true
    @AppStorage("previewLines") private var lines = 2
    @AppStorage("contactAvatars") private var avatars = true
    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
            Toggle("Show Sender Avatars", isOn: $avatars)
            Toggle("Group Conversations", isOn: $grouping)
            Toggle("Group Messages by Date", isOn: $dates)
            Picker("Preview Lines", selection: $lines) { ForEach(0...3, id: \.self) { Text($0, format: .number).tag($0) } }
            Text("Mail uses neutral controls and follows system accessibility settings.").font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped)
    }
}
struct ComposingSettings: View {
    @Environment(MailStore.self) private var store
    @AppStorage("undoSendDelay") private var delay = 10
    @AppStorage("composeFontSize") private var fontSize = 14
    @AppStorage("defaultAccount") private var defaultAccount = ""
    var body: some View {
        Form {
            Picker("Default Sending Account", selection: $defaultAccount) { Text("First Account").tag(""); ForEach(store.accounts) { Text($0.email).tag($0.id) } }
            Picker("Undo Send Delay", selection: $delay) { Text("Off").tag(0); Text("10 Seconds").tag(10); Text("20 Seconds").tag(20); Text("30 Seconds").tag(30) }
            Stepper("Default Font Size: \(fontSize)", value: $fontSize, in: 10...24)
            Text("The composer uses the system font, spell checking, text replacement, and native undo. Delayed sends require Mail to remain open.").font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped)
    }
}
struct NotificationSettings: View {
    @Environment(MailStore.self) private var store
    @AppStorage("notificationsEnabled") private var enabled = false
    @AppStorage("notificationPreview") private var preview = false
    @AppStorage("dockBadge") private var badge = true
    var body: some View {
        Form {
            Toggle("Enable Notifications", isOn: $enabled).onChange(of: enabled) { _, value in if value { Task { do { try await NotificationService.shared.requestPermission() } catch { store.error = error.localizedDescription } } } }
            Toggle("Show Subjects in Notifications", isOn: $preview)
            Toggle("Show Unread Count in Dock", isOn: $badge).onChange(of: badge) { Task { try? await store.refreshMetadata() } }
            Section("Accounts") {
                ForEach(store.accounts) { account in
                    Toggle(account.email, isOn: Binding(get: { account.notifications }, set: { value in var updated = account; updated.notifications = value; let saved = updated; Task { try? await store.repository?.saveAccount(saved); try? await store.refreshMetadata() } }))
                }
            }
        }.formStyle(.grouped)
    }
}
struct PrivacySettings: View {
    @Environment(MailStore.self) private var store
    @State private var clearing = false
    @AppStorage("blockRemoteImages") private var block = true
    @AppStorage("senderDomainIcons") private var domainIcons = false
    @AppStorage("trustedImageDomains") private var trustedImageDomains = "[]"
    var body: some View {
        Form {
            Toggle("Block Remote Images and Tracking Pixels", isOn: $block)
            Toggle("Load Sender Domain Icons", isOn: $domainIcons).onChange(of: domainIcons) { _, enabled in if !enabled { Task { await SenderImageStore.shared.clear() } } }
            Text("Looks up published BIMI logos using system DNS, with HTTPS favicons as a fallback. The logo host learns your IP address. Logos do not verify an individual message or a mark certificate. Authorized contact photos take precedence. Google account photos require signing in with profile permission.").font(.caption).foregroundStyle(.secondary)
            Section("Trusted Image Domains") {
                let rules = RemoteImageTrust(serialized: trustedImageDomains)
                if rules.domains.isEmpty { Text("No trusted domains").foregroundStyle(.secondary) }
                ForEach(rules.domains.sorted(), id: \.self) { domain in
                    HStack {
                        Label(domain, systemImage: "photo.badge.checkmark"); Spacer()
                        Button("Revoke") { var updated = rules; updated.revoke(domain); trustedImageDomains = updated.serialized }
                    }
                }
                Text("Images load automatically for messages from these sender domains, including subdomains. Rules use the sender address and do not verify identity.").font(.caption).foregroundStyle(.secondary)
            }
            Button("Clear Sender Image Cache") { Task { await SenderImageStore.shared.clear() } }
            Text("JavaScript, frames, forms, fonts, and remote stylesheets are always blocked. Loading images can reveal your IP address and that you opened a message.").font(.caption).foregroundStyle(.secondary)
            LabeledContent("Data Storage", value: "On this Mac")
            LabeledContent("Credentials", value: "macOS Keychain")
            Button("Show Local Data in Finder") {
                if let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first { NSWorkspace.shared.open(root.appendingPathComponent("Mail")) }
            }
            Button("Clear Downloaded Message Bodies…", role: .destructive) { clearing = true }.disabled(store.isSyncing)
            Text("Remove individual accounts in Accounts settings to delete their local mail and credentials.").font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped)
        .confirmationDialog("Clear locally downloaded bodies and attachments?", isPresented: $clearing) {
            Button("Clear Cache", role: .destructive) { Task { do { try await store.repository?.clearBodyCache(); await store.reload() } catch { store.error = error.localizedDescription } } }
        } message: { Text("Headers, drafts, credentials, and pending operations are retained. Message bodies will need to be downloaded again.") }
    }
}
struct ShortcutSettings: View {
    let shortcuts = [("New Message", "⌘N"), ("Reply", "⌘R"), ("Reply All", "⇧⌘R"), ("Forward", "⇧⌘F"), ("Command Palette", "⌘K"), ("Search", "⌘F"), ("Settings", "⌘,"), ("Delete Selected Message", "⌫"), ("Send", "⇧⌘D")]
    var body: some View { Form { ForEach(shortcuts, id: \.0) { LabeledContent(LocalizedStringKey($0.0), value: $0.1) } }.formStyle(.grouped) }
}
struct AdvancedSettings: View {
    @Environment(MailStore.self) private var store
    @State private var googleSecret = ""
    @State private var microsoftSecret = ""
    @State private var secretStatus = ""
    @State private var googleSecretStored = false
    @AppStorage("googleClientID") private var googleID = ""
    @AppStorage("googleRedirectURI") private var googleRedirect = "http://127.0.0.1/"
    @AppStorage("microsoftClientID") private var microsoftID = ""
    @AppStorage("microsoftRedirectURI") private var microsoftRedirect = "mailclient://oauth"
    var body: some View {
        Form {
            Section("Google OAuth") {
                TextField("Client ID", text: $googleID)
                TextField("Redirect URI", text: $googleRedirect)
                SecureField("Google Client Secret", text: $googleSecret)
                    .onSubmit { saveGoogleSecret() }
                HStack {
                    Button("Save Google Client Secret") { saveGoogleSecret() }
                        .disabled(googleSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Label(googleSecretStored ? "Saved in Keychain" : "No Google secret saved", systemImage: googleSecretStored ? "checkmark.shield" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !secretStatus.isEmpty { Text(secretStatus).font(.caption) }
                Text("If Google reports a missing client_secret, copy the Client Secret from the same Desktop client in Google Auth Platform → Clients. Save below before signing in again. Stored only in Keychain.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Microsoft OAuth") { TextField("Client ID", text: $microsoftID); TextField("Redirect URI", text: $microsoftRedirect) }
            Section("Microsoft Provider Secret — Keychain Only") {
                SecureField("Microsoft Client Secret", text: $microsoftSecret)
                Button("Save Microsoft Client Secret") {
                    do {
                        if !microsoftSecret.isEmpty { try KeychainStore().write(microsoftSecret.trimmingCharacters(in: .whitespacesAndNewlines), key: "oauth.clientSecret.microsoft") }
                        microsoftSecret = ""; secretStatus = String(localized: "Saved in Keychain")
                    } catch { secretStatus = error.localizedDescription }
                }
                if !secretStatus.isEmpty { Text(secretStatus).font(.caption) }
            }
            Text("Use provider registrations for public native clients with PKCE. No client secret is bundled. See README for setup and provider restrictions.").font(.caption).foregroundStyle(.secondary)
            Section("Pending Operations") {
                if store.pending.isEmpty { Text("No pending operations").foregroundStyle(.secondary) }
                ForEach(store.pending) { operation in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("UID \(operation.uid) · \(operation.blocked ? "Needs Review" : "Queued")").font(.headline)
                        if let error = operation.error { Text(error).font(.caption).textSelection(.enabled) }
                        HStack {
                            Button("Retry") { Task { try? await store.repository?.retryOperation(operation.id); await store.synchronize() } }
                            Button("Cancel Local Change") { Task { try? await store.repository?.cancelOperation(operation.id); await store.reload() } }
                        }
                    }
                }
            }
            Section("Pending Sent Copies") {
                ForEach(store.sentCopies) { copy in
                    VStack(alignment: .leading, spacing: 6) {
                        Text((try? copy.draft.subject) ?? "Sent Message").font(.headline)
                        if let error = copy.error { Text(error).font(.caption) }
                        Button("Retry Saving Copy") { Task { try? await store.repository?.retrySentCopy(copy.id); await store.synchronize() } }
                    }
                }
            }
            Section("SMTP Acceptance Receipts") {
                ForEach(store.drafts.filter { $0.status == "accepted" || $0.status == "uncertain" }) { draft in
                    LabeledContent(draft.subject.isEmpty ? String(localized: "No Subject") : draft.subject, value: draft.status == "accepted" ? String(localized: "Accepted") : String(localized: "Uncertain"))
                }
            }
        }.formStyle(.grouped)
            .onAppear {
                googleSecretStored = (try? KeychainStore().read("oauth.clientSecret.google"))?.isEmpty == false
            }
            .onDisappear { saveGoogleSecret() }
    }
    private func saveGoogleSecret() {
        let secret = googleSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return }
        do {
            let keychain = KeychainStore()
            try keychain.write(secret, key: "oauth.clientSecret.google")
            guard try keychain.read("oauth.clientSecret.google") == secret else {
                throw OAuthError.rejected("The Google Client Secret could not be verified in Keychain. Please save it again.")
            }
            googleSecretStored = true
            googleSecret = ""
            secretStatus = String(localized: "Saved in Keychain")
        } catch {
            secretStatus = error.localizedDescription
            store.error = error.localizedDescription
        }
    }
}
