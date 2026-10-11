import SwiftUI
import MailCore
struct AccountSetupView: View {
    var existing: Account? = nil
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var account = Account()
    @State private var password = ""
    @State private var provider = "Automatic / Custom"
    @State private var validate = true
    @State private var busy = false
    @State private var connectionStatus = ""
    @State private var connectionTask: Task<Void, Never>?
    @State private var error: String?
    @State private var oauth = OAuthAuthorizer()
    @State private var authorized = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Image(systemName: "envelope.badge.shield.half.filled").font(.system(size: 28, weight: .light)).frame(width: 60, height: 60).glassEffect(.regular, in: .rect(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 6) {
                    Text(existing == nil ? "Add Email Account" : "Account Settings").font(.system(size: 26, weight: .semibold)).tracking(-0.6)
                    Text("Connect directly to your mail provider.").font(.callout).foregroundStyle(.secondary)
                }; Spacer()
            }.padding(24)
            HStack(spacing: 6) {
                ForEach(Array([("Identity", "person.crop.circle"), ("Servers", "network"), ("Review", "checkmark.shield")].enumerated()), id: \.offset) { index, item in
                    Button { step = index; error = nil } label: {
                        Label(LocalizedStringKey(item.0), systemImage: item.1).font(.callout.weight(step == index ? .semibold : .regular)).frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(step == index ? Color.primary.opacity(0.1) : .clear, in: .capsule).contentShape(.capsule)
                    }.buttonStyle(.plain).accessibilityAddTraits(step == index ? .isSelected : [])
                }
            }.padding(.horizontal, 24).padding(.bottom, 12).disabled(busy)
            Form {
                if step == 0 {
                Section("Identity") {
                    TextField("Display Name", text: $account.name)
                    TextField("Email Address", text: $account.email)
                    Picker("Provider", selection: $provider) { ForEach(["Automatic / Custom", "Google / Workspace", "Microsoft 365 / Outlook", "IONOS"], id: \.self) { Text($0) } }
                    Button("Find Server Settings") { account = AccountPresets.applyProvider(provider, to: account) }
                }
                Section("Authentication") {
                    TextField("Username", text: $account.username)
                    Picker("Method", selection: $account.authentication) {
                        Text("Password / App Password").tag(AuthenticationMethod.password)
                        Text("Google OAuth 2.0").tag(AuthenticationMethod.googleOAuth)
                        Text("Microsoft OAuth 2.0").tag(AuthenticationMethod.microsoftOAuth)
                    }
                    if account.authentication == .password {
                        SecureField(existing == nil ? "Password or App Password" : "New Password (leave blank to keep)", text: $password)
                        Text("Credentials are stored only in macOS Keychain.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button(authorized ? "Signed In — Sign In Again…" : "Sign In with Provider…") {
                            busy = true; error = nil
                            connectionTask = Task {
                                defer { busy = false; connectionTask = nil }
                                do {
                                    try await oauth.authorize(account: account) { connectionStatus = $0 }
                                    authorized = true
                                } catch is CancellationError { }
                                catch { self.error = error.localizedDescription }
                            }
                        }
                        Text("Requires your provider client ID and registered redirect URI in Advanced settings.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                }
                if step == 1 {
                Section("Incoming Mail — IMAP") {
                    TextField("Hostname", text: $account.imapHost)
                    TextField("Port", value: $account.imapPort, format: .number.grouping(.never))
                    Picker("Security", selection: $account.imapSecurity) { ForEach(TransportSecurity.allCases, id: \.self) { Text($0.label).tag($0) } }
                }
                Section("Outgoing Mail — SMTP") {
                    TextField("Hostname", text: $account.smtpHost)
                    TextField("Port", value: $account.smtpPort, format: .number.grouping(.never))
                    Picker("Security", selection: $account.smtpSecurity) { ForEach(TransportSecurity.allCases, id: \.self) { Text($0.label).tag($0) } }
                }
                Toggle("Save a Copy of Sent Messages", isOn: $account.saveSentCopy)
                Text("Turn this off if your provider already saves sent messages, as Gmail does.").font(.caption).foregroundStyle(.secondary)
                Toggle("Verify IMAP and SMTP Before Saving", isOn: $validate)
                }
                if step == 2 {
                    Section("Ready to Connect") {
                        LabeledContent("Email", value: account.email)
                        LabeledContent("Username", value: account.username)
                        LabeledContent("IMAP", value: "\(account.imapHost):\(account.imapPort) · \(account.imapSecurity.label)")
                        LabeledContent("SMTP", value: "\(account.smtpHost):\(account.smtpPort) · \(account.smtpSecurity.label)")
                        Label("Credentials are stored only in macOS Keychain.", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                        Toggle("Verify IMAP and SMTP Before Saving", isOn: $validate)
                    }
                }
                if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            }.formStyle(.grouped).scrollContentBackground(.hidden).disabled(busy)
            HStack {
                if busy { ProgressView().controlSize(.small); Text(LocalizedStringKey(connectionStatus)).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { connectionTask?.cancel(); oauth.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                if step > 0 { Button("Back") { step -= 1 }.buttonStyle(MailGlassButtonStyle()).disabled(busy) }
                if step < 2 {
                    Button("Continue", systemImage: "arrow.right") {
                        do {
                            if step == 0 {
                                guard AddressParser.isValid(account.email) else { throw MailError.invalidAccount }
                                if account.username.isEmpty { account.username = account.email }
                                if account.imapHost.isEmpty || account.smtpHost.isEmpty { account = AccountPresets.applyProvider(provider, to: account) }
                            } else { try account.validate() }
                            error = nil; step += 1
                        } catch { self.error = error.localizedDescription }
                    }.buttonStyle(MailGlassButtonStyle()).keyboardShortcut(.defaultAction).disabled(busy)
                } else {
                    Button(existing == nil ? "Add Account" : "Save") {
                        busy = true; error = nil
                        connectionStatus = "Checking account…"
                        connectionTask = Task {
                            defer { busy = false; connectionTask = nil }
                            do {
                                try await store.saveAccount(account, password: password, validate: validate) { connectionStatus = $0 }
                                try Task.checkCancellation()
                                password = ""; dismiss()
                            } catch is CancellationError { }
                            catch { self.error = error.localizedDescription }
                        }
                    }.buttonStyle(MailGlassButtonStyle()).keyboardShortcut(.defaultAction).disabled(busy)
                }
            }.padding(20)
        }.mailSurface().frame(width: 580, height: 640).background(Color(nsColor: .textBackgroundColor)).onAppear { if let existing { account = existing } }
            .onDisappear { connectionTask?.cancel(); oauth.cancel() }
    }
}
