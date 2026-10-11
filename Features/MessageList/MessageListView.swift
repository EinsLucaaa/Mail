import SwiftUI
import MailCore
struct MessageListView: View {
    @State private var collapsedDates: Set<String> = []
    @Environment(MailStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage("groupByDate") private var groupByDate = true
    private var localDrafts: Bool { if case .role(.drafts) = store.scope { return store.search.isEmpty }; return false }
    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text(store.title).font(.system(size: 24, weight: .semibold)).tracking(-0.7)
                    Spacer()
                    Menu {
                        Toggle("Oldest First", isOn: $store.oldestFirst)
                        Toggle("Group by Date", isOn: $groupByDate)
                    } label: { Image(systemName: "arrow.up.arrow.down").accessibilityLabel("Sort and Filter") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
                MailboxFilterTabs(unreadOnly: $store.unreadOnly).disabled(localDrafts)

            }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 18)
            Divider()
            if localDrafts {
                List {
                    Text("On My Mac").font(.system(size: 11, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                        .foregroundStyle(.secondary).padding(.vertical, 8).selectionDisabled().listRowSeparator(.hidden)
                    ForEach(store.drafts.filter { $0.status != "accepted" }) { draft in
                        Button {
                            store.openDraft(draft); openWindow(id: "compose", value: draft.id)
                        } label: { DraftMessageRow(draft: draft) }
                            .buttonStyle(.plain).listRowBackground(Color.clear)
                    }
                    if !store.messages.isEmpty {
                        Text("On Server").font(.system(size: 11, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                            .foregroundStyle(.secondary).padding(.vertical, 8).selectionDisabled().listRowSeparator(.hidden)
                        messageRows
                    }
                }.listStyle(.inset).scrollContentBackground(.hidden).background(Color(nsColor: .textBackgroundColor))
            } else if store.messages.isEmpty && !store.isLoading {
                ContentUnavailableView {
                    Label(store.accounts.isEmpty ? "No accounts yet" : "You're all caught up", systemImage: "tray")
                } description: {
                    Text(LocalizedStringKey(store.accounts.isEmpty ? "Your connected accounts appear here." : store.search.isEmpty ? "No messages in this view." : "Try another search. Only locally indexed messages are searched."))
                }.frame(maxHeight: .infinity)
            } else {
                List(selection: $store.selection) {
                    if groupByDate {
                        ForEach(["Today", "Yesterday", "This Week", "Earlier"], id: \.self) { group in
                            let messages = store.messages.filter { category($0.date) == group }
                            if !messages.isEmpty {
                                Button {
                                    if collapsedDates.contains(group) { collapsedDates.remove(group) } else { collapsedDates.insert(group) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(LocalizedStringKey(group)).font(.system(size: 11, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                                        Text(messages.count, format: .number).font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.tertiary)
                                        Spacer()
                                        Image(systemName: collapsedDates.contains(group) ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .medium))
                                    }.foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 12).padding(.bottom, 4).contentShape(.rect)
                                }.buttonStyle(.plain).selectionDisabled().listRowSeparator(.hidden).listRowBackground(Color.clear)
                                    .accessibilityLabel(LocalizedStringKey(group))
                                    .accessibilityValue(collapsedDates.contains(group) ? String(localized: "Collapsed") : String(localized: "Expanded"))
                                if !collapsedDates.contains(group) { ForEach(messages) { row($0) } }

                            }
                        }
                    } else { messageRows }
                    if store.hasMore { Button("Load More Messages") { Task { await store.reload(append: true) } }.disabled(store.isLoading) }
                }.listStyle(.inset).scrollContentBackground(.hidden).onDeleteCommand { store.delete() }
            }
            MailboxActivityFooter()
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: store.oldestFirst) { Task { await store.reload() } }
        .onChange(of: store.unreadOnly) { Task { await store.reload() } }
    }
    @ViewBuilder private var messageRows: some View { ForEach(store.messages) { row($0) } }
    private func row(_ message: MailMessage) -> some View {
        MessageRow(message: message).tag(message.id)
            .draggable(message.id)
            .contextMenu {
                Button("Reply") { compose(message, "reply") }
                Button("Reply All") { compose(message, "replyAll") }
                Button("Forward") { compose(message, "forward") }
                Divider()
                Button(message.isRead ? "Mark as Unread" : "Mark as Read") { store.act(.read(!message.isRead), ids: targets(message)) }
                Button(message.isStarred ? "Unstar" : "Star") { store.act(.star(!message.isStarred), ids: targets(message)) }
                Button("Archive") { store.move(role: .archive, ids: targets(message)) }
                Button("Delete") { store.delete(ids: targets(message)) }
                Menu("Move To") {
                    ForEach(store.folders.filter { $0.accountID == message.accountID && $0.id != message.folderID }) { folder in
                        Button(folder.displayName) { store.act(.move(folder.name), ids: targets(message)) }
                    }
                }
                Divider()
                Button("Open in New Window") { openWindow(id: "message", value: message.id) }
            }
    }
    private func targets(_ message: MailMessage) -> Set<String> { store.selection.contains(message.id) ? store.selection : [message.id] }
    private func compose(_ message: MailMessage, _ mode: String) { if let id = store.createDraft(message: message, mode: mode) { openWindow(id: "compose", value: id) } }
    private func category(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .weekOfYear) { return "This Week" }; return "Earlier"
    }
}
struct DraftMessageRow: View {
    let draft: Draft
    @AppStorage("previewLines") private var previewLines = 2
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "square.and.pencil").font(.system(size: 14)).foregroundStyle(.secondary)
                .frame(width: 36, height: 36).background(.quaternary, in: .circle).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(draft.subject.isEmpty ? String(localized: "No Subject") : draft.subject).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(Date(timeIntervalSince1970: draft.updated), format: .dateTime.month(.abbreviated).day()).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                Text(draft.to.isEmpty ? String(localized: "No Recipients") : draft.to).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                if previewLines > 0 && !draft.text.isEmpty { Text(draft.text).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(3).lineLimit(previewLines) }
                if draft.status == "uncertain" { Label("Delivery Uncertain", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary) }
                if !draft.attachments.isEmpty { Image(systemName: "paperclip").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityLabel("Has Attachments") }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).contentShape(.rect).accessibilityElement(children: .combine)
    }
}
struct MessageRow: View {
    @Environment(MailStore.self) private var store
    let message: MailMessage
    @AppStorage("previewLines") private var previewLines = 2
    @AppStorage("contactAvatars") private var avatars = true
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if avatars { SenderAvatar(sender: message.sender).padding(.top, 2) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    SearchMarkedText(value: SenderAvatar.name(message.sender), query: store.search).font(.system(size: 13, weight: message.isRead ? .medium : .semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(message.date, format: .dateTime.month(.abbreviated).day()).font(.system(size: 11)).foregroundStyle(.tertiary)
                    if !message.isRead { Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.tint).accessibilityHidden(true) }
                }
                SearchMarkedText(value: message.subject.isEmpty ? String(localized: "No Subject") : message.subject, query: store.search).font(.system(size: 13, weight: message.isRead ? .regular : .medium)).lineLimit(1)
                if previewLines > 0 { SearchMarkedText(value: message.preview.isEmpty ? message.recipients : message.preview, query: store.search).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(3).lineLimit(previewLines) }
                if message.isStarred || message.hasAttachments {
                    HStack(spacing: 7) {
                        if message.isStarred { Image(systemName: "star.fill").accessibilityLabel("Starred") }
                        if message.hasAttachments { Image(systemName: "paperclip").accessibilityLabel("Has Attachments") }
                    }.font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(message.isRead ? "" : String(localized: "Unread")) \(message.sender), \(message.subject), \(message.date.formatted())")
    }
}
struct SenderAvatar: View {
    let sender: String
    var size: CGFloat = 36
    @AppStorage("senderDomainIcons") private var remoteIcons = false
    @State private var image: NSImage?
    static func name(_ sender: String) -> String {
        let name = sender.components(separatedBy: "<").first?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: "") ?? sender
        return name.isEmpty ? sender : name
    }
    private var initials: String {
        let name = Self.name(sender).components(separatedBy: "@").first ?? sender
        return name.split(whereSeparator: { $0.isWhitespace || $0 == "." }).prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
    var body: some View {
        ZStack {
            Circle().fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(size * 0.18)
            } else {
                Text(initials.isEmpty ? "?" : initials).font(.system(size: size * 0.32, weight: .semibold)).foregroundStyle(.secondary)
            }
        }.frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
            .task(id: "\(sender):\(remoteIcons)") {
                image = nil
                if let data = await SenderImageStore.shared.image(sender: sender, remote: remoteIcons), !Task.isCancelled { image = NSImage(data: data) }
            }
    }
}


struct MailboxFilterTabs: View {
    @Binding var unreadOnly: Bool
    var body: some View {
        HStack(spacing: 4) {
            filter("All mail", symbol: "tray", unread: false)
            filter("Unread", symbol: "envelope.badge", unread: true)
        }.padding(4)
            .accessibilityElement(children: .contain).accessibilityLabel("Message Filter")
    }
    private func filter(_ title: String, symbol: String, unread: Bool) -> some View {
        let selected = unreadOnly == unread
        return Button { unreadOnly = unread } label: {
            Label(LocalizedStringKey(title), systemImage: symbol)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .foregroundStyle(selected ? .primary : .secondary)
                .overlay(alignment: .bottom) { if selected { Rectangle().fill(.primary).frame(height: 1) } }
                .contentShape(.capsule)
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MailboxActivityFooter: View {
    @Environment(MailStore.self) private var store
    @State private var showLoading = false
    @State private var showErrors = false
    var body: some View {
        HStack(spacing: 8) {
            if store.isSyncing || showLoading {
                ProgressView().controlSize(.mini).frame(width: 14, height: 14)
            } else {
                Image(systemName: store.syncErrors.isEmpty ? "checkmark.circle" : "exclamationmark.circle")
                    .frame(width: 14, height: 14)
            }
            Text(store.isSyncing ? store.status : showLoading ? String(localized: "Loading messages…") : store.status.isEmpty ? String(localized: "Mail is stored on this Mac") : store.status)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if !store.syncErrors.isEmpty {
                Button("Synchronization Details", systemImage: "info.circle") { showErrors.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                    .popover(isPresented: $showErrors) {
                        ScrollView { VStack(alignment: .leading, spacing: 12) {
                            Text("Synchronization Details").font(.headline)
                            ForEach(Array(store.syncErrors.enumerated()), id: \.offset) { _, error in Text(error).textSelection(.enabled) }
                        }.padding(16) }.frame(width: 340, height: 240)
                    }
            }
            Button("Get New Mail", systemImage: "arrow.clockwise") { Task { await store.synchronize() } }
                .labelStyle(.iconOnly).buttonStyle(.plain).disabled(store.isSyncing)
        }.font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 16).frame(height: 34)
            .background(Color(nsColor: .textBackgroundColor))
            .task(id: store.isLoading) {
                showLoading = false
                guard store.isLoading else { return }
                do { try await Task.sleep(for: .milliseconds(250)); try Task.checkCancellation(); showLoading = true } catch { }
            }
    }
}

struct AccountAvatar: View {
    let account: Account
    @AppStorage("accountPhotoRevision") private var photoRevision = 0
    var size: CGFloat = 28
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFill().frame(width: size, height: size).clipShape(.circle) }
            else { SenderAvatar(sender: "\(account.name) <\(account.email)>", size: size) }
        }.accessibilityLabel("Account profile picture")
            .task(id: "\(account.id):\(account.email):\(photoRevision)") {
                image = nil
                if let data = await SenderImageStore.shared.accountImage(account), !Task.isCancelled { image = NSImage(data: data) }
            }
    }
}
