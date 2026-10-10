import SwiftUI
import MailCore
struct SidebarView: View {
    @Environment(MailStore.self) private var store
    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.fill").font(.system(size: 19, weight: .medium))
                    Text("Mail").font(.system(size: 24, weight: .semibold)).tracking(-0.7)
                    Spacer()
                }
                Button { store.showPalette = true } label: {
                    HStack { Label("Quick actions", systemImage: "magnifyingglass"); Spacer(); Text("⌘K").font(.caption).foregroundStyle(.tertiary) }
                }.buttonStyle(.plain).padding(10).mailGlassSurface()
            }.padding(18)
        List(selection: Binding<MailScope?>(get: { store.scope }, set: { if let value = $0 { store.scope = value } })) {
            Section("Overview") {
                row("All Inboxes", symbol: "tray.2", scope: .allInboxes, count: inboxUnread)
                row("Unread", symbol: "envelope.badge", scope: .unread, count: store.counts.values.reduce(0, +))
                row("Starred", symbol: "star", scope: .starred)
                row("Snoozed", symbol: "clock", scope: .snoozed)
            }
            Section("Mailboxes") {
                ForEach(FolderRole.allCases.filter { $0 != .other }, id: \.self) { role in
                    row(role.title, symbol: role.symbol, scope: .role(role), count: role == .drafts ? store.drafts.filter { $0.status == "draft" }.count : unread(role))
                }
            }
            Section("Connected accounts") {
                ForEach(store.accounts) { account in
                    DisclosureGroup {
                        ForEach(store.folders.filter { $0.accountID == account.id }) { folder in
                            row(folder.displayName, symbol: folder.role.symbol, scope: .folder(folder.id), count: store.counts[folder.id] ?? 0)
                                .dropDestination(for: String.self) { ids, _ in
                                    let messages = store.messages.filter { ids.contains($0.id) }
                                    guard messages.allSatisfy({ $0.accountID == folder.accountID }) else { return false }
                                    store.act(.move(folder.name), ids: Set(ids)); return true
                                }
                        }
                    } label: {
                        Label { VStack(alignment: .leading) { Text(account.name.isEmpty ? account.email : account.name); Text(account.email).font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: "person.crop.circle") }
                    }.tag(MailScope.account(account.id))
                }
                Button("Add Account…", systemImage: "plus") { store.showAccountSetup = true }.buttonStyle(.plain)
            }
        }.listStyle(.sidebar).scrollContentBackground(.hidden)
        .background(Color(nsColor: .textBackgroundColor))
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                if !store.pending.isEmpty { Label("\(store.pending.count) pending changes", systemImage: "arrow.triangle.2.circlepath").font(.caption) }
                HStack(spacing: 6) { Image(systemName: store.isSyncing ? "arrow.triangle.2.circlepath" : "checkmark.circle"); Text(store.status.isEmpty ? String(localized: "Mail is stored on this Mac") : store.status).lineLimit(1) }.font(.caption).foregroundStyle(.secondary).help(store.status)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
        }.background(Color(nsColor: .textBackgroundColor))
        .toolbar(removing: .sidebarToggle)
    }
    private var inboxUnread: Int { unread(.inbox) }
    private func unread(_ role: FolderRole) -> Int { store.folders.filter { $0.role == role }.reduce(0) { $0 + (store.counts[$1.id] ?? 0) } }
    private func row(_ title: String, symbol: String, scope: MailScope, count: Int = 0) -> some View {
        HStack { Label(LocalizedStringKey(title), systemImage: symbol); Spacer(); if count > 0 { Text(count, format: .number).font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit() } }.tag(scope)
    }
}
