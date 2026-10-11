import SwiftUI
import MailCore

@main struct MailApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = MailStore()
    @AppStorage("appearance") private var appearance = "system"
    init() { UserDefaults.standard.register(defaults: ["senderDomainIcons": true, "aiEnabled": true, "aiSummaries": true, "aiActionItems": true, "syncInterval": 120, "syncOnLaunch": true, "undoSendDelay": 10, "blockRemoteImages": true, "dockBadge": true, "composeFontSize": 14, "googleRedirectURI": "http://127.0.0.1/", "microsoftRedirectURI": "mailclient://oauth"]) }
    var body: some Scene {
        WindowGroup("Mail", id: "main") {
            MainView(delegate: delegate).environment(store).mailSurface().preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .task { delegate.store = store; await store.start() }
                .onOpenURL { url in
                    guard url.scheme == "mailto", let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let id = store.createDraft() else { return }
                    var draft = store.composeDrafts[id] ?? Draft()
                    draft.to = components.path
                    for item in components.queryItems ?? [] {
                        switch item.name.lowercased() { case "subject": draft.subject = item.value ?? ""; case "body": draft.text = item.value ?? ""; case "cc": draft.cc = item.value ?? ""; case "bcc": draft.bcc = item.value ?? ""; default: break }
                    }
                    store.composeDrafts[id] = draft; delegate.openComposer?(id)
                }
        }.windowToolbarStyle(.unified).defaultSize(width: 1280, height: 800).commands { MailCommands(store: store); TextFormattingCommands() }
        WindowGroup("New Message", id: "compose", for: String.self) { $id in
            if let id { ComposerView(draftID: id).environment(store).mailSurface().preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil) }
        }.windowToolbarStyle(.unifiedCompact).defaultSize(width: 740, height: 680)
        WindowGroup("Message", id: "message", for: String.self) { $id in
            if let id { MessageWindow(messageID: id).environment(store).mailSurface().preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil) }
        }.defaultSize(width: 800, height: 720)
        Settings { SettingsView().environment(store).mailSurface().preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil) }
    }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: MailStore?
    var openComposer: ((String) -> Void)?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, !store.sending.isEmpty || !store.delayedSends.isEmpty else { return .terminateNow }
        let alert = NSAlert(); alert.messageText = String(localized: "Mail is sending a message")
        alert.informativeText = String(localized: "Wait for sending to finish before quitting. Drafts are saved locally.")
        alert.addButton(withTitle: String(localized: "Keep Mail Open")); alert.runModal(); return .terminateCancel
    }
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "New Message"), action: #selector(newMessage), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "All Inboxes"), action: #selector(inbox), keyEquivalent: "")
        for item in menu.items { item.target = self }; return menu
    }
    @objc private func newMessage() { NSApp.activate(); if let id = store?.createDraft() { openComposer?(id) } }
    @objc private func inbox() { store?.scope = .allInboxes; NSApp.activate() }
}
struct MailCommands: Commands {
    let store: MailStore
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .newItem) { Button("New Message", systemImage: "square.and.pencil") { compose() }.keyboardShortcut("n") }
        CommandMenu("Message") {
            Button("Reply", systemImage: "arrowshape.turn.up.left") { compose("reply") }.keyboardShortcut("r").disabled(store.selectedMessage == nil)
            Button("Reply All") { compose("replyAll") }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(store.selectedMessage == nil)
            Button("Forward") { compose("forward") }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(store.selectedMessage == nil)
            Divider()
            Button("Mark as Read") { store.act(.read(true)) }.keyboardShortcut("u", modifiers: [.command, .shift]).disabled(store.selection.isEmpty)
            Button("Archive") { store.move(role: .archive) }.keyboardShortcut("a", modifiers: [.command, .control]).disabled(store.selection.isEmpty)
            Button("Delete") { store.delete() }.keyboardShortcut(.delete, modifiers: []).disabled(store.selection.isEmpty)
            Button("Open in New Window") { if let message = store.selectedMessage { openWindow(id: "message", value: message.id) } }.disabled(store.selection.count != 1)
        }
        CommandGroup(after: .textEditing) { Button("Search Mail") { store.focusSearch = true }.keyboardShortcut("f") }
        CommandMenu("Assistant") { Button("Open AI Assistant", systemImage: "apple.intelligence") { store.ai.assistantPresented.toggle() }.keyboardShortcut("i", modifiers: [.command, .option]) }
        CommandMenu("Mailbox") {
            Button("Get New Mail") { Task { await store.synchronize() } }.keyboardShortcut("r", modifiers: [.command, .shift, .control])
            Button("Command Palette") { store.showPalette = true }.keyboardShortcut("k")
            Button("Add Account…") { store.showAccountSetup = true }
        }
    }
    private func compose(_ mode: String = "new") { if let id = store.createDraft(message: mode == "new" ? nil : store.selectedMessage, mode: mode) { openWindow(id: "compose", value: id) } }
}
