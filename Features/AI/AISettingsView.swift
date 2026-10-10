import SwiftUI
import MailCore
struct AISettingsView: View {
    @Environment(MailStore.self) private var store
    @AppStorage("aiEnabled") private var enabled = true
    @AppStorage("aiSummaries") private var summaries = true
    @AppStorage("aiClassification") private var classification = false
    @AppStorage("aiActionItems") private var actionItems = true
    @AppStorage("aiReplyStyle") private var replyStyle = "professional"
    @AppStorage("aiLanguage") private var language = "Original language"
    @State private var error: String?
    var body: some View {
        Form {
            Section("Apple Intelligence") {
                Toggle("Enable AI Features", isOn: $enabled).onChange(of: enabled) { _, value in if !value { store.ai.clearConversation() } }
                Label(store.ai.availability.description, systemImage: store.ai.availability == .available ? "checkmark.circle" : "info.circle").foregroundStyle(.secondary)
                Button("Check Availability") { Task { await store.ai.refreshAvailability() } }
            }
            Section("Email Analysis") {
                Toggle("Enable Summaries", isOn: $summaries)
                Toggle("Classify Viewed Messages", isOn: $classification)
                Toggle("Enable Action Item Extraction", isOn: $actionItems)
                Text("Classification adds local metadata only. It runs lazily for viewed emails and never moves or deletes messages. Reply-needed searches cover previously analyzed mail; PDF searches cover downloaded attachment metadata.").font(.caption).foregroundStyle(.secondary)
            }.disabled(!enabled)
            Section("Writing") {
                Picker("Default Reply Style", selection: $replyStyle) { Text("Short").tag("short"); Text("Friendly").tag("friendly"); Text("Professional").tag("professional") }
                Picker("Output Language", selection: $language) { Text("Original Language").tag("Original language"); Text("English").tag("English"); Text("German").tag("German") }
            }.disabled(!enabled)
            Section("Privacy") {
                Text("Email AI processing stays on this Mac. No API keys, external AI services, analytics or cloud backend. Assistant conversations are held in memory only. Generated text always needs your review.").font(.caption).foregroundStyle(.secondary)
                Button("Clear AI Cache", role: .destructive) { Task { do { try await store.ai.service?.clearCache(); store.ai.cacheEpoch += 1 } catch { self.error = error.localizedDescription } } }
                Button("Clear Assistant Conversation", role: .destructive) { store.ai.clearConversation() }
                if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            }
        }.formStyle(.grouped).task { await store.ai.refreshAvailability() }
    }
}
