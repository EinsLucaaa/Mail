import SwiftUI
import UIKit
import MailCore

struct MobileMainView: View {
    @Environment(MailStore.self) private var store
    @State private var settings = false
    @State private var composer: String?
    @State private var assistant = false
    @State private var searchPresented = false
    @AppStorage("ipadMailDockPlacement") private var dockPlacement = "bottom"
    private var usesDock: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    @State private var visibility: NavigationSplitViewVisibility = .all
    var body: some View {
        @Bindable var store = store
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: Binding<MailScope?>(get: { store.scope }, set: { if let value = $0 { store.scope = value } })) {
                Section("Overview") {
                    mailbox("All Inboxes", "tray.2", .allInboxes)
                    mailbox("Unread", "envelope.badge", .unread)
                    mailbox("Starred", "star", .starred)
                    mailbox("Snoozed", "clock", .snoozed)
                }
                Section("Mailboxes") { ForEach(FolderRole.allCases.filter { $0 != .other }, id: \.self) { mailbox($0.title, $0.symbol, .role($0)) } }
                Section("Accounts") {
                    ForEach(store.accounts) { account in
                        DisclosureGroup {
                            ForEach(store.folders.filter { $0.accountID == account.id }) { folder in mailbox(folder.displayName, folder.role.symbol, .folder(folder.id)) }
                        } label: {
                            HStack { MobileAvatar(sender: "\(account.name) <\(account.email)>", account: account); VStack(alignment: .leading) { Text(account.name); Text(account.email).font(.caption).foregroundStyle(.secondary) } }
                        }.tag(MailScope.account(account.id))
                    }
                    Button("Add Account", systemImage: "plus") { store.showAccountSetup = true }
                }
            }.navigationTitle("Mail").listStyle(.sidebar)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 8) {
                            Image("MailBrand").resizable().scaledToFit().frame(width: 26, height: 26).accessibilityHidden(true)
                            Text("Mail").font(.headline)
                        }
                    }
                    ToolbarItem(placement: .bottomBar) { Button("Settings", systemImage: "gearshape") { settings = true } }
                }
        } content: {
            MobileMessageList(composer: $composer).navigationTitle(store.title)
                .navigationBarTitleDisplayMode(usesDock ? .inline : .large)
                .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 420)
                .searchable(text: $store.search, isPresented: $searchPresented, prompt: "Search all accounts")
                .toolbarBackground(Color(uiColor: .secondarySystemBackground), for: .bottomBar)
                .toolbarBackground(.visible, for: .bottomBar)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if !usesDock {
                            Button("Assistant", systemImage: "apple.intelligence") { assistant = true }
                            Button("New Message", systemImage: "square.and.pencil") { composer = store.createDraft() }.disabled(store.accounts.isEmpty)
                        }
                    }
                }
        } detail: {
            if let message = store.selectedMessage {
                MobileMessageDetail(message: message, composer: $composer).id(message.id)
            } else if store.accounts.isEmpty {
                MailWelcomeView { store.showAccountSetup = true }
            } else {
                ContentUnavailableView("Select a message", systemImage: "envelope.open", description: Text("Your messages are stored on this device."))
                    .background(Color(uiColor: .secondarySystemBackground))
            }
        }
        .background(Color(uiColor: .secondarySystemBackground).ignoresSafeArea())
        .safeAreaInset(edge: .leading, spacing: 0) {
            if usesDock && dockPlacement == "left" { Color.clear.frame(width: 84).allowsHitTesting(false) }
        }
        .safeAreaInset(edge: .trailing, spacing: 0) {
            if usesDock && dockPlacement == "right" { Color.clear.frame(width: 84).allowsHitTesting(false) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if usesDock && dockPlacement == "bottom" { Color.clear.frame(height: 76).allowsHitTesting(false) }
        }
        .overlay {
            if usesDock {
                IPadMailDock(canCompose: !store.accounts.isEmpty, mailboxes: {
                    withAnimation { visibility = visibility == .all ? .doubleColumn : .all }
                }, search: {
                    visibility = .doubleColumn; searchPresented = true
                }, compose: {
                    composer = store.createDraft()
                }, assistant: {
                    assistant = true
                }, settings: {
                    settings = true
                })
            }
        }
        .onChange(of: store.scope) { store.selection.removeAll(); Task { await store.reload() } }
        .onChange(of: store.search) { store.scheduleSearch() }
        .onChange(of: store.unreadOnly) { Task { await store.reload() } }
        .sheet(isPresented: $settings) { NavigationStack { MobileSettingsView() }.environment(store) }
        .sheet(isPresented: $store.showAccountSetup) { NavigationStack { MobileAccountSetup() }.environment(store) }
        .sheet(isPresented: Binding(get: { composer != nil }, set: { if !$0 { composer = nil } })) {
            if let id = composer { NavigationStack { MobileComposer(draftID: id) }.environment(store).interactiveDismissDisabled(store.sending.contains(id)) }
        }
        .sheet(isPresented: $assistant) { NavigationStack { MobileAssistant(composer: $composer) }.environment(store) }
        .alert("Mail", isPresented: Binding(get: { store.error != nil || store.startupError != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? store.startupError ?? "") }
        .confirmationDialog("Permanently delete selected messages?", isPresented: Binding(get: { !store.permanentDeleteIDs.isEmpty }, set: { if !$0 { store.permanentDeleteIDs.removeAll() } })) {
            Button("Delete Permanently", role: .destructive) { let ids = store.permanentDeleteIDs; store.permanentDeleteIDs.removeAll(); store.act(.delete, ids: ids) }
        }
        .onOpenURL { url in
            guard url.scheme == "mailto", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let id = store.createDraft() else { return }
            var draft = store.composeDrafts[id] ?? Draft(); draft.to = parts.path
            for item in parts.queryItems ?? [] {
                switch item.name { case "subject": draft.subject = item.value ?? ""; case "body": draft.text = item.value ?? ""; case "cc": draft.cc = item.value ?? ""; default: break }
            }
            store.composeDrafts[id] = draft; composer = id
        }
    }
    private func mailbox(_ title: String, _ symbol: String, _ scope: MailScope) -> some View {
        HStack { Label(LocalizedStringKey(title), systemImage: symbol); Spacer(); if let count = count(scope), count > 0 { Text(count, format: .number).monospacedDigit().font(.caption).foregroundStyle(.secondary) } }.tag(scope)
    }
    private func count(_ scope: MailScope) -> Int? {
        if case .role(.drafts) = scope { return store.drafts.filter { $0.status == "draft" }.count }
        return store.folders.filter { folder in
            switch scope { case .allInboxes: folder.role == .inbox; case .role(let role): folder.role == role; case .folder(let id): folder.id == id; case .account(let id): folder.accountID == id; case .unread: true; default: false }
        }.reduce(0) { $0 + (store.counts[$1.id] ?? 0) }
    }
}

struct MobileMessageList: View {
    @Environment(MailStore.self) private var store
    @Binding var composer: String?
    private var drafts: Bool { if case .role(.drafts) = store.scope { return store.search.isEmpty }; return false }
    var body: some View {
        @Bindable var store = store
        List(selection: Binding<String?>(get: { store.selection.first }, set: { store.selection = $0.map { [$0] } ?? [] })) {
            if drafts {
                Section("On this device") {
                    ForEach(store.drafts.filter { $0.status != "accepted" }) { draft in
                        Button { store.openDraft(draft); composer = draft.id } label: {
                            VStack(alignment: .leading, spacing: 5) { Text(draft.subject.isEmpty ? String(localized: "No Subject") : draft.subject).font(.headline); Text(draft.to).font(.subheadline).foregroundStyle(.secondary); Text(draft.text).font(.caption).lineLimit(2).foregroundStyle(.secondary) }.foregroundStyle(.primary)
                        }.listRowBackground(Color(uiColor: .secondarySystemBackground)).swipeActions { Button("Delete", role: .destructive) { Task { try? await store.repository?.deleteDraft(draft.id); await store.reload() } } }
                    }
                }
            }
            ForEach(["Today", "Yesterday", "This Week", "Earlier"], id: \.self) { group in
                let messages = store.messages.filter { category($0.date) == group }
                if !messages.isEmpty {
                    Section(LocalizedStringKey(group)) {
                        ForEach(messages) { message in
                            NavigationLink(value: message.id) { MobileMessageRow(message: message) }
                                .listRowBackground(Color(uiColor: .secondarySystemBackground))
                                .swipeActions(edge: .trailing) {
                                    Button("Delete", role: .destructive) { store.delete(ids: [message.id]) }
                                    Button("Archive") { store.move(role: .archive, ids: [message.id]) }.tint(.secondary)
                                }
                                .swipeActions(edge: .leading) { Button(message.isRead ? "Unread" : "Read") { store.act(.read(!message.isRead), ids: [message.id]) }; Button("Star") { store.act(.star(!message.isStarred), ids: [message.id]) } }
                                .contextMenu {
                                    Button("Reply", systemImage: "arrowshape.turn.up.left") { composer = store.createDraft(message: message, mode: "reply") }
                                    Button("Snooze until tomorrow", systemImage: "clock") { store.act(.snooze(Calendar.current.date(byAdding: .day, value: 1, to: Date())?.timeIntervalSince1970), ids: [message.id]) }
                                    Menu("Move To") { ForEach(store.folders.filter { $0.accountID == message.accountID }) { folder in Button(folder.displayName) { store.act(.move(folder.name), ids: [message.id]) } } }
                                }
                        }
                    }
                }
            }
            if store.hasMore {
                Button { Task { await store.reload(append: true) } } label: {
                    HStack {
                        Spacer()
                        if store.isLoading { ProgressView().controlSize(.small) }
                        Text("Load More Messages")
                        Spacer()
                    }.padding(.vertical, 8)
                }.disabled(store.isLoading)
                    .listRowBackground(Color(uiColor: .secondarySystemBackground))
            }
        }.listStyle(.plain).scrollContentBackground(.hidden)
            .background(Color(uiColor: .secondarySystemBackground)).refreshable { await store.synchronize() }
            .overlay { if store.messages.isEmpty && !drafts { if store.isLoading { ProgressView() } else if !store.search.isEmpty { ContentUnavailableView.search(text: store.search) } else { ContentUnavailableView { Label(store.accounts.isEmpty ? String(localized: "Add an account") : String(localized: "No messages"), systemImage: "tray") } description: { Text(store.accounts.isEmpty ? String(localized: "Connect your email account to get started.") : String(localized: "This mailbox is empty.")) } actions: { if store.accounts.isEmpty { Button("Add Account", systemImage: "plus") { store.showAccountSetup = true }.buttonStyle(.glass) } } } } }
            .safeAreaInset(edge: .bottom) {
                HStack { if store.isSyncing { ProgressView().controlSize(.mini) }; Text(store.status.isEmpty ? String(localized: "Stored on this device") : store.status).lineLimit(1); Spacer(); Button("Refresh", systemImage: "arrow.clockwise") { Task { await store.synchronize() } }.labelStyle(.iconOnly).disabled(store.isSyncing) }.font(.caption).foregroundStyle(.secondary).padding(.horizontal).frame(height: 34).background(Color(uiColor: .secondarySystemBackground))
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Filter", systemImage: "line.3.horizontal.decrease") { Toggle("Unread only", isOn: $store.unreadOnly); Toggle("Oldest first", isOn: $store.oldestFirst) }
                }
            }.onChange(of: store.oldestFirst) { Task { await store.reload() } }
    }
    private func category(_ date: Date) -> String { let c = Calendar.current; if c.isDateInToday(date) { return "Today" }; if c.isDateInYesterday(date) { return "Yesterday" }; return c.isDate(date, equalTo: Date(), toGranularity: .weekOfYear) ? "This Week" : "Earlier" }
}
struct MobileMessageRow: View {
    let message: MailMessage
    @Environment(MailStore.self) private var store
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            MobileAvatar(sender: message.sender)
            VStack(alignment: .leading, spacing: 5) {
                HStack { SearchMarkedText(value: mobileSenderName(message.sender), query: store.search).fontWeight(message.isRead ? .medium : .bold); Spacer(); Text(message.date, format: .dateTime.month().day()).font(.caption).foregroundStyle(.secondary) }
                SearchMarkedText(value: message.subject, query: store.search).font(.subheadline).fontWeight(message.isRead ? .regular : .semibold).lineLimit(1)
                SearchMarkedText(value: message.preview, query: store.search).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                HStack { if !message.isRead { Image(systemName: "circle.fill").font(.system(size: 6)) }; if message.isStarred { Image(systemName: "star.fill") }; if message.hasAttachments { Image(systemName: "paperclip") } }.font(.caption2).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 10).accessibilityElement(children: .combine)
    }
}
func mobileSenderName(_ sender: String) -> String { sender.components(separatedBy: "<").first?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: "") ?? sender }
