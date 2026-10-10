import SwiftUI
import MailCore

struct WritingSelection: Identifiable {
    let id = UUID()
    let action: WritingAction
    let text: String
    let original: String
    let range: NSRange
}
struct AIWritingToolsView: View {
    let selection: WritingSelection
    let replace: (String) throws -> Void
    let insert: (String) throws -> Void
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("aiLanguage") private var language = "Original language"
    @AppStorage("aiEnabled") private var enabled = true
    @State private var generationID = UUID()
    @State private var output = ""
    @State private var targetLanguage = "German"
    @State private var running = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(LocalizedStringKey(selection.action.rawValue), systemImage: "sparkles").font(.title2.weight(.semibold))
            if selection.action == .translate {
                Picker("Translate To", selection: $targetLanguage) { Text("German").tag("German"); Text("English").tag("English"); Text("French").tag("French"); Text("Spanish").tag("Spanish") }
            }
            HSplitView {
                VStack(alignment: .leading) {
                    Text("Original").font(.caption).foregroundStyle(.secondary)
                    ScrollView { Text(selection.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                }
                VStack(alignment: .leading) {
                    Text("Preview").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $output).accessibilityLabel("AI Writing Preview").disabled(running)
                }
            }.frame(minHeight: 240)
            if running { HStack { ProgressView().controlSize(.small); Text("Generating on this Mac…") } }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            Text("Your draft stays unchanged until you choose Replace or Insert. Changed text keeps its initial text style; mixed formatting inside the selection may change. Review facts and commitments.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Regenerate") { generate() }.disabled(running)
                Spacer()
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(output, forType: .string) }.disabled(output.isEmpty || running)
                Button("Insert") { apply(insert) }.disabled(output.isEmpty || running || selection.action == .subject)
                Button(selection.action == .subject ? "Use Subject" : "Replace") { apply(replace) }.disabled(output.isEmpty || running).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 760, height: 460)
        .task { generate() }.onDisappear { task?.cancel() }
        .onChange(of: enabled) { if !enabled { task?.cancel(); dismiss() } }
        .onChange(of: targetLanguage) { if selection.action == .translate { generate() } }
    }
    private func generate() {
        task?.cancel(); guard let service = store.ai.service else { return }
        generationID = UUID(); let id = generationID
        running = true; error = nil
        task = Task {
            defer { if generationID == id { running = false } }
            do { output = try await service.rewrite(selection.text, action: selection.action, language: selection.action == .translate ? targetLanguage : language) }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
    private func apply(_ operation: (String) throws -> Void) {
        do { try operation(output); dismiss() } catch { self.error = error.localizedDescription }
    }
}
