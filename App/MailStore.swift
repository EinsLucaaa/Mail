import SwiftUI
import Observation
import MailCore
import UserNotifications
import OSLog
#if os(iOS)
import UIKit
#endif

@MainActor @Observable
final class MailStore {
    var repository: MailRepository?
    var sync: SyncEngine?
    var ai = AIViewModel()
    var accounts: [Account] = []
    var folders: [Folder] = []
    var messages: [MailMessage] = []
    var counts: [String: Int] = [:]
    var drafts: [Draft] = []
    var signatures: [Signature] = []
    var pending: [PendingOperation] = []
    var sentCopies: [SentCopyOperation] = []
    var permanentDeleteIDs: Set<String> = []
    var scope: MailScope = .allInboxes
    var selection: Set<String> = []
    var search = ""
    var oldestFirst = false
    var unreadOnly = false
    var hasMore = false
    var isLoading = true
    var isSyncing = false
    private var syncRequested = false
    var error: String?
    var startupError: String?
    var status = ""
    var syncErrors: [String] = []
    var lastSynchronized: Date?
    var showAccountSetup = false
    var showPalette = false
    var inspector = false
    var composeDrafts: [String: Draft] = [:]
    var sending: Set<String> = []
    var sendErrors: [String: String] = [:]
    var delayedSends: Set<String> = []
    var focusSearch = false
    @ObservationIgnored private var reloadID = UUID()
    @ObservationIgnored private var initializationTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var periodicTask: Task<Void, Never>?
    @ObservationIgnored private var sendTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "local.Mail", category: "Application")
    var selectedMessage: MailMessage? { messages.first { selection.contains($0.id) } }
    var title: String {
        if !search.isEmpty { return String(localized: "Search Results") }
        switch scope {
        case .allInboxes: return String(localized: "All Inboxes")
        case .unread: return String(localized: "Unread")
        case .starred: return String(localized: "Starred")
        case .snoozed: return String(localized: "Snoozed")
        case .role(let role): return role.title
        case .folder(let id): return folders.first { $0.id == id }?.displayName ?? String(localized: "Mailbox")
        case .account(let id): return accounts.first { $0.id == id }?.name ?? String(localized: "Account")
        }
    }
    func start() async {
        if let initializationTask { await initializationTask.value; return }
        let task = Task { await initialize() }; initializationTask = task; await task.value
    }
    private func initialize() async {
        guard repository == nil else { return }
        do {
            let repo = try await Task.detached(priority: .userInitiated) {
                let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Mail", isDirectory: true)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                return try MailRepository(path: root.appendingPathComponent("Mail.sqlite").path)
            }.value
            repository = repo; sync = SyncEngine(repository: repo); ai.service = AIService(repository: repo)
            try await refreshMetadata(); await reload()
            #if os(macOS)
            periodicTask = Task { [weak self] in
                if !UserDefaults.standard.bool(forKey: "syncOnLaunch") { try? await Task.sleep(for: .seconds(max(30, UserDefaults.standard.integer(forKey: "syncInterval")))) }
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.synchronize()
                    let seconds = max(30, UserDefaults.standard.integer(forKey: "syncInterval") == 0 ? 120 : UserDefaults.standard.integer(forKey: "syncInterval"))
                    try? await Task.sleep(for: .seconds(seconds))
                }
            }
            #endif
        } catch { startupError = error.localizedDescription; isLoading = false }
    }
    #if os(iOS)
    func activate() async {
        await start()
        guard periodicTask == nil else { return }
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.synchronize()
                do { try await Task.sleep(for: .seconds(max(30, UserDefaults.standard.integer(forKey: "syncInterval")))) } catch { return }
            }
        }
    }
    func suspend() async {
        periodicTask?.cancel(); periodicTask = nil
        for account in accounts { await sync?.stopIdle(accountID: account.id) }
    }
    #endif
    func refreshMetadata() async throws {
        guard let repository else { return }
        accounts = try await repository.accounts(); folders = try await repository.folders(); counts = try await repository.unreadCounts()
        drafts = try await repository.drafts(); signatures = try await repository.signatures(); pending = try await repository.pending(); sentCopies = try await repository.sentCopies()
        for account in accounts where !signatures.contains(where: { $0.accountID == account.id }) {
            let key = "signatureTemplatesCreated.\(account.id)"
            guard !UserDefaults.standard.bool(forKey: key) else { continue }
            for style in ["compact", "professional"] {
                var profile = SignatureProfile(); profile.fullName = account.name; profile.email = account.email; profile.style = style
                var signature = Signature(accountID: account.id, name: style == "compact" ? String(localized: "Compact") : String(localized: "Professional"), text: profile.text)
                signature.id = "template-\(account.id)-\(style)"; signature.profile = profile
                try await repository.saveSignature(signature)
                if style == "compact", UserDefaults.standard.string(forKey: "defaultSignature.\(account.id)") == nil { UserDefaults.standard.set(signature.id, forKey: "defaultSignature.\(account.id)") }
            }
            UserDefaults.standard.set(true, forKey: key)
        }
        signatures = try await repository.signatures()
        let inboxIDs = Set(folders.filter { $0.role == .inbox }.map(\.id))
        let count = counts.filter { inboxIDs.contains($0.key) }.values.reduce(0, +)
        #if os(macOS)
        NSApplication.shared.dockTile.badgeLabel = UserDefaults.standard.object(forKey: "dockBadge") as? Bool == false || count == 0 ? nil : String(count)
        #else
        if UserDefaults.standard.bool(forKey: "dockBadge") { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
        #endif
    }
    func reload(append: Bool = false) async {
        guard let repository else { return }
        let id = UUID(); reloadID = id; isLoading = true
        let requestedScope = scope; let requestedSearch = search
        let requestedUnread = unreadOnly; let requestedOrder = oldestFirst
        let offset = append ? messages.count : 0
        defer { if reloadID == id { isLoading = false } }
        do {
            let page = try await repository.messages(scope: requestedScope, search: requestedSearch, limit: 101, offset: offset, oldestFirst: requestedOrder, unreadOnly: requestedUnread)
            try Task.checkCancellation()
            guard reloadID == id, requestedScope == scope, requestedSearch == search,
                  requestedUnread == unreadOnly, requestedOrder == oldestFirst else { return }
            hasMore = page.count > 100
            if append { messages.append(contentsOf: page.prefix(100)) } else { messages = Array(page.prefix(100)) }
            selection.formIntersection(Set(messages.map(\.id)))
            try await refreshMetadata()
        } catch is CancellationError {} catch { if reloadID == id { self.error = error.localizedDescription } }
    }

    func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)); try Task.checkCancellation(); await self?.reload() } catch { }
        }
    }
    func synchronize() async {
        guard let sync else { return }
        guard !isSyncing else { syncRequested = true; return }
        isSyncing = true
        defer {
            isSyncing = false
            if syncRequested {
                syncRequested = false
                Task { [weak self] in await self?.synchronize() }
            }
        }
        var failures: [String] = []
        for account in accounts {
            status = "\(String(localized: "Synchronizing")) \(account.email)…"
            let result = await sync.synchronize(account: account) { [weak self] in await self?.reload() }
            failures.append(contentsOf: result.errors)
            await NotificationService.shared.notify(messages: result.inserted, account: account)
            await sync.startIdle(account: account) { [weak self] in await self?.synchronize() }
        }
        await reload()
        syncErrors = failures
        if failures.isEmpty { lastSynchronized = Date() }
        status = failures.isEmpty ? String(localized: "Up to date") : String(localized: "Synchronization needs attention")
        if !failures.isEmpty { logger.error("Synchronization has \(failures.count) errors") }
    }
    func saveAccount(_ account: Account, password: String, validate: Bool, progress: @MainActor (String) -> Void = { _ in }) async throws {
        guard let repository else { throw MailError.noAccount }
        try account.validate()
        let keychain = KeychainStore()
        let previous = try? keychain.read(account.id)
        if account.authentication == .password && !password.isEmpty { try keychain.write(password, key: account.id) }
        do {
            if validate {
                let transport = IMAPTransport(account: account)
                progress("Checking incoming mail — IMAP…")
                do { try await transport.connect(); await transport.disconnect(); try Task.checkCancellation() }
                catch {
                    await transport.disconnect()
                    try Task.checkCancellation()
                    throw MailError.operationConflict("Incoming mail (IMAP): \(error.localizedDescription)")
                }
                progress("Checking outgoing mail — SMTP…")
                do { try await SMTPTransport().validate(account: account) }
                catch {
                    try Task.checkCancellation()
                    throw MailError.operationConflict("Outgoing mail (SMTP): \(error.localizedDescription)")
                }
            }
            try Task.checkCancellation()
            progress("Saving account…")
            try await repository.saveAccount(account)
        } catch {
            if account.authentication == .password && !password.isEmpty {
                if let previous { try? keychain.write(previous, key: account.id) } else { try? keychain.remove(account.id) }
            }
            throw error
        }
        await sync?.stopIdle(accountID: account.id)
        try await refreshMetadata(); Task { await synchronize() }
    }
    func removeAccount(_ account: Account) async throws {
        guard let repository else { return }
        await sync?.stopIdle(accountID: account.id)
        // Removing local account data is explicit; credentials are removed after the database succeeds.
        try await repository.removeAccount(account.id)
        try KeychainStore().remove(account.id); try KeychainStore().remove(account.id + ".oauth")
        await reload()
    }
    func act(_ action: MessageAction, ids: Set<String>? = nil) {
        let ids = Array(ids ?? selection)
        Task {
            do { try await repository?.enqueue(ids: ids, action: action); await reload(); await synchronize() }
            catch { self.error = error.localizedDescription }
        }
    }
    func delete(ids: Set<String>? = nil) {
        let targets = ids ?? selection
        // Determine each message's mailbox without relying on the selected global view.
        let permanent = Set(messages.filter { message in targets.contains(message.id) && folders.first(where: { $0.id == message.folderID })?.role == .trash }.map(\.id))
        if !permanent.isEmpty { permanentDeleteIDs = permanent }
        let recoverable = targets.subtracting(permanent)
        if !recoverable.isEmpty { move(role: .trash, ids: recoverable) }
    }
    func move(role: FolderRole, ids: Set<String>? = nil) {
        let selected = messages.filter { (ids ?? selection).contains($0.id) }
        Task {
            do {
                for message in selected {
                    guard let destination = folders.first(where: { $0.accountID == message.accountID && $0.role == role && $0.id != message.folderID }) else { throw MailError.missingFolder }
                    try await repository?.enqueue(ids: [message.id], action: .move(destination.name))
                }
                await reload(); await synchronize()
            } catch { self.error = error.localizedDescription }
        }
    }
    func createDraft(message: MailMessage? = nil, mode: String = "new", bodyPrefix: String = "") -> String? {
        guard !accounts.isEmpty else { showAccountSetup = true; return nil }
        let preferred = UserDefaults.standard.string(forKey: "defaultAccount") ?? ""
        let accountID = message?.accountID ?? accounts.first(where: { $0.id == preferred })?.id ?? accounts[0].id
        var draft = Draft(accountID: accountID)
        if let message {
            draft.quoteSourceID = message.id; draft.quoteMode = mode
            if mode == "forward" { draft.subject = "Fwd: " + message.subject }
            else {
                draft.to = message.replyTo.isEmpty ? message.sender : message.replyTo
                draft.subject = message.subject.lowercased().hasPrefix("re:") ? message.subject : "Re: " + message.subject
                draft.inReplyTo = message.messageID; draft.references = [message.threadID, message.messageID].filter { !$0.isEmpty }.joined(separator: " ")
                if mode == "replyAll" {
                    let own = Set(accounts.map { $0.email.lowercased() })
                    let others = ((try? AddressParser.addresses(message.recipients + (message.cc.isEmpty ? "" : ", " + message.cc))) ?? []).filter { !own.contains($0.lowercased()) }
                    draft.cc = others.joined(separator: ", ")
                }
            }
        }
        #if os(macOS)
        let signatureID = UserDefaults.standard.string(forKey: "defaultSignature.\(accountID)") ?? ""
        if let signature = signatures.first(where: { $0.id == signatureID && $0.accountID == accountID }) {
            let content = NSMutableAttributedString(string: "\n\n"); content.append(SignatureRenderer.render(signature))
            let output = EmailHTML.export(content); draft.text = output.text; draft.html = output.html; draft.attachments = output.images
            draft.rtf = content.rtf(from: NSRange(location: 0, length: content.length), documentAttributes: [:])
        }
        if !bodyPrefix.isEmpty {
            let content = NSMutableAttributedString(string: bodyPrefix, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor])
            if let rtf = draft.rtf, let signature = NSAttributedString(rtf: rtf, documentAttributes: nil) { content.append(signature) }
            else { content.append(NSAttributedString(string: draft.text)) }
            let output = EmailHTML.export(content); draft.text = output.text; draft.html = output.html; draft.attachments = output.images
            draft.rtf = content.rtf(from: NSRange(location: 0, length: content.length), documentAttributes: [:])
        }
        #else
        let signatureID = UserDefaults.standard.string(forKey: "defaultSignature.\(accountID)") ?? ""
        if let signature = signatures.first(where: { $0.id == signatureID && $0.accountID == accountID }) {
            let content = NSMutableAttributedString(string: "\n\n"); content.append(SignatureRenderer.render(signature))
            let output = EmailHTML.export(content); draft.text = output.text; draft.html = output.html; draft.attachments = output.images
            draft.rtf = try? content.data(from: NSRange(location: 0, length: content.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        }
        if !bodyPrefix.isEmpty {
            let content = NSMutableAttributedString(string: bodyPrefix, attributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.label])
            if let rtf = draft.rtf, let signature = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) { content.append(signature) }
            else { content.append(NSAttributedString(string: draft.text)) }
            let output = EmailHTML.export(content); draft.text = output.text; draft.html = output.html; draft.attachments = output.images
            draft.rtf = try? content.data(from: NSRange(location: 0, length: content.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        }
        #endif
        let id = draft.id; composeDrafts[id] = draft
        let initial = draft
        Task { try? await repository?.saveDraft(initial); try? await refreshMetadata() }
        return id
    }
    func openDraft(_ draft: Draft) { composeDrafts[draft.id] = draft }
    func saveDraft(_ draft: Draft) async {
        guard !sending.contains(draft.id) && !delayedSends.contains(draft.id) else { return }
        if let live = composeDrafts[draft.id], ["accepted", "sending", "uncertain"].contains(live.status), live.status != draft.status { return }
        composeDrafts[draft.id] = draft
        do { try await repository?.saveDraft(draft); drafts = try await repository?.drafts() ?? [] } catch { self.error = error.localizedDescription }
    }
    func send(_ draft: Draft) {
        guard !sending.contains(draft.id), sendTasks[draft.id] == nil, let account = accounts.first(where: { $0.id == draft.accountID }), let repository else { return }
        sendErrors[draft.id] = nil
        do { _ = try MIMECodec.email(draft: draft, account: account) } catch { sendErrors[draft.id] = error.localizedDescription; return }
        let delay = max(0, UserDefaults.standard.integer(forKey: "undoSendDelay"))
        delayedSends.insert(draft.id)
        sendTasks[draft.id] = Task {
            defer { delayedSends.remove(draft.id); sending.remove(draft.id); sendTasks[draft.id] = nil }
            do {
                try await repository.saveDraft(draft)
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }; try Task.checkCancellation()
                delayedSends.remove(draft.id); sending.insert(draft.id)
                var sendingDraft = draft; sendingDraft.status = "sending"; try await repository.saveDraft(sendingDraft)
                do {
                    _ = try await SMTPTransport().send(draft: sendingDraft, account: account)
                } catch {
                    sendingDraft.status = (error as? MailError).map { if case .smtpUncertain = $0 { return true }; return false } == true ? "uncertain" : "draft"
                    try await repository.saveDraft(sendingDraft); composeDrafts[draft.id] = sendingDraft; throw error
                }
                sendingDraft.status = "accepted"; composeDrafts[draft.id] = sendingDraft
                // After a 2xx response, a database error must never turn this back into a sendable draft.
                try await repository.recordAcceptance(draft: sendingDraft, account: account)
                status = String(localized: "Message accepted by the SMTP server")
                await synchronize(); try await refreshMetadata()
            } catch is CancellationError { status = String(localized: "Send cancelled; draft saved") }
            catch { sendErrors[draft.id] = error.localizedDescription; try? await refreshMetadata() }
        }
    }
    func undoSend(_ id: String) { if delayedSends.contains(id) { sendTasks[id]?.cancel() } }
    func loadBody(_ message: MailMessage) async throws -> MessageBody {
        guard let account = accounts.first(where: { $0.id == message.accountID }), let folder = folders.first(where: { $0.id == message.folderID }), let sync else { throw MailError.noAccount }
        return try await sync.loadBody(message: message, folder: folder, account: account)
    }
    func attachmentData(_ attachment: CachedAttachment, message: MailMessage) async throws -> Data {
        guard let account = accounts.first(where: { $0.id == message.accountID }), let folder = folders.first(where: { $0.id == message.folderID }), let sync else { throw MailError.noAccount }
        return try await sync.loadAttachment(message: message, folder: folder, account: account, attachmentID: attachment.id)
    }
    func attachmentURL(_ attachment: CachedAttachment, message: MailMessage) async throws -> URL {
        guard let account = accounts.first(where: { $0.id == message.accountID }), let folder = folders.first(where: { $0.id == message.folderID }), let sync else { throw MailError.noAccount }
        let data = try await sync.loadAttachment(message: message, folder: folder, account: account, attachmentID: attachment.id)
        return try await AttachmentFiles.write(data: data, filename: attachment.filename)
    }
}
extension FolderRole {
    var title: String {
        switch self {
        case .inbox: String(localized: "Inbox")
        case .sent: String(localized: "Sent")
        case .drafts: String(localized: "Drafts")
        case .archive: String(localized: "Archive")
        case .junk: String(localized: "Junk")
        case .trash: String(localized: "Trash")
        case .other: String(localized: "Mailbox")
        }
    }
    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .sent: "paperplane"
        case .drafts: "doc"
        case .archive: "archivebox"
        case .junk: "exclamationmark.shield"
        case .trash: "trash"
        case .other: "folder"
        }
    }
}
