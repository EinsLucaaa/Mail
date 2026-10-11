import SwiftUI
import MailCore

struct MobileAccountSetup: View {
    var existing: Account? = nil
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var account = Account()
    @State private var password = ""
    @State private var verify = true
    @State private var authorized = false
    @State private var busy = false
    @State private var status = ""
    @State private var error: String?
    @State private var authorizer = MobileOAuthAuthorizer()
    @State private var task: Task<Void, Never>?
    var body: some View {
        Form {
            Section("Identity") { TextField("Display Name", text: $account.name); TextField("Email Address", text: $account.email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled(); Button("Find Server Settings") { account = AccountPresets.configure(account) } }
            Section("Authentication") {
                TextField("Username", text: $account.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("Method", selection: $account.authentication) { Text("Password / App Password").tag(AuthenticationMethod.password); Text("Google OAuth").tag(AuthenticationMethod.googleOAuth); Text("Microsoft OAuth").tag(AuthenticationMethod.microsoftOAuth) }
                if account.authentication == .password { SecureField("Password (leave blank to keep)", text: $password) }
                else {
                    Button(authorized ? "Signed In — Sign In Again" : "Sign In with Provider") {
                        if account.username.isEmpty { account.username = account.email }
                        busy = true; error = nil
                        task = Task { defer { busy = false }; do { try await authorizer.authorize(account) { status = $0 }; authorized = true } catch is CancellationError { } catch { self.error = error.localizedDescription } }
                    }
                    Text("Configure an iOS OAuth client in Settings → Advanced. Google requires an iOS client registered to this app’s bundle ID; a Desktop client is not compatible.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Incoming Mail — IMAP") { TextField("Hostname", text: $account.imapHost).textInputAutocapitalization(.never).autocorrectionDisabled(); TextField("Port", value: $account.imapPort, format: .number).keyboardType(.numberPad); security($account.imapSecurity) }
            Section("Outgoing Mail — SMTP") { TextField("Hostname", text: $account.smtpHost).textInputAutocapitalization(.never).autocorrectionDisabled(); TextField("Port", value: $account.smtpPort, format: .number).keyboardType(.numberPad); security($account.smtpSecurity); Toggle("Save Sent Copy", isOn: $account.saveSentCopy) }
            Section { Toggle("Verify connection before saving", isOn: $verify); Toggle("Notifications", isOn: $account.notifications) }
            if let error { Section { Text(error).foregroundStyle(.red).textSelection(.enabled) } }
        }.disabled(busy).navigationTitle(existing == nil ? "Add Account" : "Account Settings").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { if busy { HStack { ProgressView(); Text(LocalizedStringKey(status)).font(.caption) }.padding().frame(maxWidth: .infinity).background(.background) } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); authorizer.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    if account.username.isEmpty { account.username = account.email }; busy = true; error = nil
                    task = Task { defer { busy = false }; do { try await store.saveAccount(account, password: password, validate: verify) { status = $0 }; password = ""; dismiss() } catch is CancellationError { } catch { self.error = error.localizedDescription } }
                }.disabled(busy) }
            }.onAppear { if let existing { account = existing } }
            .onDisappear { task?.cancel(); authorizer.cancel() }
    }
    private func security(_ value: Binding<TransportSecurity>) -> some View { Picker("Security", selection: value) { ForEach(TransportSecurity.allCases, id: \.self) { Text($0.label).tag($0) } } }
}
