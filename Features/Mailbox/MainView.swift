import SwiftUI
import MailCore

struct MainView: View {
    let delegate: AppDelegate
    @Environment(MailStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var visibility: NavigationSplitViewVisibility = .all
    @FocusState private var searchFocused: Bool
    var body: some View {
        @Bindable var store = store
        NavigationSplitView(columnVisibility: $visibility) {
            SidebarView().mailContentInsets().navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } content: {
            MessageListView().mailContentInsets().navigationSplitViewColumnWidth(min: 300, ideal: 380, max: 520)
        } detail: {
            Group {
            if store.accounts.isEmpty { WelcomeView() }
            else if let message = store.selectedMessage, store.selection.count == 1 { MessageDetailView(message: message).id(message.id) }
            else if store.selection.count > 1 { ContentUnavailableView("Multiple Messages", systemImage: "envelope.stack", description: Text("\(store.selection.count) messages selected")) }
            else { ReadingSpaceView() }
            }.mailContentInsets().toolbar { messageToolbar }
        }
        .navigationTitle("Mail").toolbar(removing: .title).toolbar(removing: .sidebarToggle)
        .onChange(of: store.focusSearch) { _, value in if value { searchFocused = true; store.focusSearch = false } }
        .onChange(of: store.search) { store.scheduleSearch() }
        .onChange(of: store.scope) { store.selection.removeAll(); Task { await store.reload() } }
        .inspector(isPresented: Binding(get: { store.inspector || store.ai.assistantPresented }, set: { value in if !value { store.inspector = false; store.ai.assistantPresented = false } })) {
            if store.ai.assistantPresented { AIAssistantView().mailContentInsets().background(Color(nsColor: .textBackgroundColor)) }
            else
            if let message = store.selectedMessage {
                Form {
                    LabeledContent("Account", value: store.accounts.first { $0.id == message.accountID }?.email ?? "")
                    LabeledContent("Mailbox", value: store.folders.first { $0.id == message.folderID }?.name ?? "")
                    LabeledContent("Message ID", value: message.messageID)
                    LabeledContent("UID", value: String(message.uid))
                    LabeledContent("Date", value: message.date.formatted())
                    LabeledContent("From", value: message.sender)
                    LabeledContent("To", value: message.recipients)
                    if !message.cc.isEmpty { LabeledContent("CC", value: message.cc) }
                }.formStyle(.grouped).textSelection(.enabled).inspectorColumnWidth(min: 260, ideal: 300, max: 400)
            }
        }
        .confirmationDialog("Permanently delete selected messages?", isPresented: Binding(get: { !store.permanentDeleteIDs.isEmpty }, set: { if !$0 { store.permanentDeleteIDs.removeAll() } })) {
            Button("Delete Permanently", role: .destructive) { let ids = store.permanentDeleteIDs; store.permanentDeleteIDs.removeAll(); store.act(.delete, ids: ids) }
            Button("Cancel", role: .cancel) { store.permanentDeleteIDs.removeAll() }
        } message: { Text("This removes these messages from the server. It cannot be undone.") }
        .sheet(isPresented: $store.showAccountSetup) { AccountSetupView().environment(store) }
        .sheet(isPresented: $store.showPalette) { CommandPalette().environment(store) }
        .alert("Mail", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("OK") { store.error = nil } } message: { Text(store.error ?? "") }
        .overlay {
            if let error = store.startupError { ContentUnavailableView("Mail Could Not Open Its Database", systemImage: "externaldrive.badge.exclamationmark", description: Text(error)) }
        }
        .frame(minWidth: 880, minHeight: 540)
        .onAppear {
            delegate.openComposer = { id in openWindow(id: "compose", value: id) }
        }
    }
    @ToolbarContentBuilder private var messageToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                visibility = visibility == .all ? .doubleColumn : .all
            } label: {
                Image(systemName: "rectangle.leadinghalf.inset.filled")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(MailGlassButtonStyle())
            .help(visibility == .all ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar"))
            .accessibilityLabel(visibility == .all ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar"))
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) {
            Button("Get New Mail", systemImage: "arrow.clockwise") { Task { await store.synchronize() } }
                .labelStyle(.iconOnly).buttonStyle(MailGlassButtonStyle()).disabled(store.isSyncing).help("Get New Mail")
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) {
            Button("New Message", systemImage: "square.and.pencil") { if let id = store.createDraft() { openWindow(id: "compose", value: id) } }
                .labelStyle(.titleAndIcon).buttonStyle(MailGlassButtonStyle()).help("New Message (⌘N)")
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) {
            Button("AI Assistant", systemImage: "apple.intelligence") { store.inspector = false; store.ai.assistantPresented.toggle() }
                .labelStyle(.iconOnly).buttonStyle(MailGlassButtonStyle()).help("AI Assistant")
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("Archive", systemImage: "archivebox") { store.move(role: .archive) }.disabled(store.selection.isEmpty)
                Button("Delete", systemImage: "trash") { store.delete() }.disabled(store.selection.isEmpty)
                Divider()
                Button("Mark as Read") { store.act(.read(true)) }.disabled(store.selection.isEmpty)
                Button("Mark as Unread") { store.act(.read(false)) }.disabled(store.selection.isEmpty)
                Button("Star") { store.act(.star(true)) }.disabled(store.selection.isEmpty)
                Button("Unstar") { store.act(.star(false)) }.disabled(store.selection.isEmpty)
                Button("Snooze Until Tomorrow") { store.act(.snooze(Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400).timeIntervalSince1970)) }.disabled(store.selection.isEmpty)
                Button("Unsnooze") { store.act(.snooze(nil)) }.disabled(store.selection.isEmpty)
                Divider()
                Button("Message Information", systemImage: "info.circle") { store.inspector.toggle() }.disabled(store.selectedMessage == nil)
            } label: { Label("More Actions", systemImage: "ellipsis") }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize().padding(8)
                .mailGlassSurface()
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search all accounts", text: Binding(get: { store.search }, set: { store.search = $0 }))
                    .textFieldStyle(.plain).focused($searchFocused).accessibilityLabel("Search all accounts")
                if !store.search.isEmpty { Button("Clear Search", systemImage: "xmark.circle.fill") { store.search = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary) }
            }.padding(.horizontal, 12).padding(.vertical, 9).frame(width: 240)
                .mailGlassSurface()
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .status) {
            if store.isSyncing { ProgressView().controlSize(.small).accessibilityLabel("Synchronizing") }
        }.sharedBackgroundVisibility(.hidden)
    }

}
struct CommandPalette: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var selection: String? = "New Message"
    @FocusState private var searchFocused: Bool
    private let actions = ["New Message", "Get New Mail", "All Inboxes", "Unread", "Starred", "Archive", "Delete", "Add Account", "Search Mail"]
    private var matches: [String] {
        actions.filter { query.isEmpty || String(localized: String.LocalizationValue($0)).localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Quick actions").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button("Cancel", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(MailGlassButtonStyle()).keyboardShortcut(.cancelAction)
            }.padding(20)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Commands", text: $query).textFieldStyle(.plain).focused($searchFocused)
                    .onSubmit { runSelection() }
                    .onKeyPress(.downArrow) { stepSelection(1); return .handled }
                    .onKeyPress(.upArrow) { stepSelection(-1); return .handled }
                if !query.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }.padding(12).mailGlassSurface().padding(.horizontal, 20).padding(.bottom, 12)
            List(selection: $selection) {
                ForEach(matches, id: \.self) { action in
                    HStack(spacing: 12) {
                        Image(systemName: symbol(action)).font(.system(size: 15)).frame(width: 22)
                        Text(LocalizedStringKey(action)).font(.system(size: 13, weight: .medium))
                        Spacer()
                        if action == "New Message" { Text("⌘N").font(.caption).foregroundStyle(.tertiary) }
                        if action == "Search Mail" { Text("⌘F").font(.caption).foregroundStyle(.tertiary) }
                    }.padding(.vertical, 7).contentShape(.rect).tag(action)
                        .foregroundStyle(enabled(action) ? .primary : .tertiary)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .onTapGesture { if enabled(action) { execute(action); dismiss() } }
                }
            }.listStyle(.inset).scrollContentBackground(.hidden)
            .overlay { if matches.isEmpty { ContentUnavailableView.search(text: query) } }
            HStack {
                Image(systemName: "arrow.up.arrow.down"); Text("Select an action")
                Spacer()
                Button("Open", systemImage: "return") { runSelection() }
                    .buttonStyle(MailGlassButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(selection.map { !matches.contains($0) || !enabled($0) } ?? true)
            }.font(.caption).foregroundStyle(.secondary).padding(20)
        }.frame(width: 480, height: 480).mailSurface()
        .onAppear { searchFocused = true }
        .onChange(of: query) { selection = matches.first }
    }
    private func runSelection() {
        guard let selection, matches.contains(selection), enabled(selection) else { return }
        execute(selection); dismiss()
    }
    private func stepSelection(_ step: Int) {
        guard !matches.isEmpty else { return }
        let current = selection.flatMap { matches.firstIndex(of: $0) } ?? 0
        selection = matches[min(max(current + step, 0), matches.count - 1)]
    }
    private func enabled(_ action: String) -> Bool {
        if action == "Archive" || action == "Delete" { return !store.selection.isEmpty }
        if action == "Get New Mail" { return !store.isSyncing && !store.accounts.isEmpty }
        if action == "New Message" { return !store.accounts.isEmpty }
        return true
    }
    private func symbol(_ action: String) -> String {
        switch action {
        case "New Message": "square.and.pencil"
        case "Get New Mail": "arrow.clockwise"
        case "All Inboxes": "tray.2"
        case "Unread": "envelope.badge"
        case "Starred": "star"
        case "Archive": "archivebox"
        case "Delete": "trash"
        case "Add Account": "person.badge.plus"
        default: "magnifyingglass"
        }
    }
    func execute(_ action: String) {
        switch action {
        case "New Message": if let id = store.createDraft() { openWindow(id: "compose", value: id) }
        case "Get New Mail": Task { await store.synchronize() }
        case "All Inboxes": store.scope = .allInboxes
        case "Unread": store.scope = .unread
        case "Starred": store.scope = .starred
        case "Archive": store.move(role: .archive)
        case "Delete": store.delete()
        case "Add Account": store.showAccountSetup = true
        case "Search Mail": store.focusSearch = true
        default: break
        }
    }
}

struct WelcomeView: View {
    @Environment(MailStore.self) private var store
    var body: some View {
        ContentUnavailableView {
            Label {
                Text("Your inbox. Your space.").font(.system(size: 34, weight: .semibold)).tracking(-1)
            } icon: { Image(systemName: "tray.2").font(.system(size: 52, weight: .light)).foregroundStyle(.secondary) }
        } description: {
            VStack(spacing: 18) {
                Text("A quieter home for your email.")
                    .font(.body).foregroundStyle(.secondary)
                HStack(spacing: 20) {
                    Label("Local first", systemImage: "internaldrive")
                    Label("Private by default", systemImage: "lock")
                }.font(.caption).foregroundStyle(.tertiary)
            }
        } actions: {
            Button("Connect an account", systemImage: "plus") { store.showAccountSetup = true }
                .buttonStyle(.borderedProminent).tint(.primary).controlSize(.large)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor))
    }
}


struct ReadingSpaceView: View {
    @Environment(MailStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing: 22) {
            GlassEffectContainer(spacing: 16) {
                HStack(spacing: 16) {
                    Image(systemName: "tray").font(.system(size: 22, weight: .light))
                        .frame(width: 58, height: 58).glassEffect(.regular, in: .circle)
                    Image(systemName: "envelope.open").font(.system(size: 34, weight: .light))
                        .frame(width: 88, height: 88).glassEffect(.regular, in: .rect(cornerRadius: 26))
                    Image(systemName: "paperplane").font(.system(size: 22, weight: .light))
                        .frame(width: 58, height: 58).glassEffect(.regular, in: .circle)
                }.foregroundStyle(.secondary).accessibilityHidden(true)
            }
            VStack(spacing: 8) {
                Text("Your Reading Space").font(.system(size: 26, weight: .semibold)).tracking(-0.7)
                Text("Select a message. Take your time.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Button("New Message", systemImage: "square.and.pencil") { if let id = store.createDraft() { openWindow(id: "compose", value: id) } }.buttonStyle(MailGlassButtonStyle())
                Button("Search Mail", systemImage: "magnifyingglass") { store.focusSearch = true }.buttonStyle(MailGlassButtonStyle())
            }.controlSize(.large).padding(.top, 4)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor))
    }
}
