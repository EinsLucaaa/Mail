import Foundation
import SwiftMail

public struct MailboxSnapshot: Sendable {
    public var validity: Int64
    public var flags: [Int64: (Bool, Bool)]
    public init(validity: Int64, flags: [Int64: (Bool, Bool)]) { self.validity = validity; self.flags = flags }
}
public protocol MailTransport: Sendable {
    func connect() async throws
    func disconnect() async
    func folders() async throws -> [Folder]
    func snapshot(folder: Folder) async throws -> MailboxSnapshot
    func headers(folder: Folder, uids: [Int64], validity: Int64) async throws -> [MailMessage]
    func body(message: MailMessage, folder: Folder) async throws -> MessageBody
    func attachment(message: MailMessage, folder: Folder, id: String) async throws -> Data
    func saveSentCopy(draft: Draft, folder: Folder) async throws
    func apply(operation: PendingOperation, folder: Folder) async throws
}
public actor IMAPTransport: MailTransport {
    private let account: Account
    private let server: IMAPServer
    private let credentials: any CredentialStore
    private let tokens: OAuthTokenService
    public init(account: Account, credentials: any CredentialStore = KeychainStore(), tokens: OAuthTokenService = OAuthTokenService()) {
        self.account = account; self.credentials = credentials; self.tokens = tokens
        server = IMAPServer(host: account.imapHost, port: account.imapPort, transportSecurity: account.imapSecurity == .implicitTLS ? .implicitTLS : .startTLS, responseBufferLimit: 16 * 1024 * 1024)
    }
    init(account: Account, server: IMAPServer, credentials: any CredentialStore) {
        self.account = account; self.server = server; self.credentials = credentials; self.tokens = OAuthTokenService(credentials: credentials)
    }
    public func connect() async throws {
        try await server.connect()
        if account.authentication == .password { try await server.login(username: account.username, password: credentials.read(account.id)) }
        else {
            let configuration = try OAuthPreferences.configuration(for: account.authentication)
            let token = try await tokens.accessToken(account: account, configuration: configuration)
            try await server.authenticateXOAUTH2(email: account.username, accessToken: token)
        }
    }
    public func disconnect() async { try? await server.disconnect() }
    public func folders() async throws -> [Folder] {
        try await server.listMailboxes().filter(\.isSelectable).map { info in
            let role: FolderRole
            if info.attributes.contains(.inbox) || info.name.uppercased() == "INBOX" { role = .inbox }
            else if info.attributes.contains(.sent) { role = .sent }
            else if info.attributes.contains(.drafts) { role = .drafts }
            else if info.attributes.contains(.archive) { role = .archive }
            else if info.attributes.contains(.junk) { role = .junk }
            else if info.attributes.contains(.trash) { role = .trash }
            else {
                role = switch info.name.lowercased().components(separatedBy: info.hierarchyDelimiter ?? "/").last ?? "" {
                case "sent", "sent messages", "gesendet": .sent
                case "drafts", "entwürfe": .drafts
                case "archive", "archiv", "all mail": .archive
                case "junk", "spam": .junk
                case "trash", "deleted messages", "deleted items", "papierkorb": .trash
                default: .other
                }
            }
            return Folder(accountID: account.id, name: info.name, delimiter: info.hierarchyDelimiter, role: role)
        }
    }
    public func snapshot(folder: Folder) async throws -> MailboxSnapshot {
        let selection = try await server.selectMailbox(folder.name)
        var flags: [Int64: (Bool, Bool)] = [:]
        if selection.messageCount > 0 {
            for info in try await server.fetchMessageInfosBulk(using: UIDSet(UID(UInt32(1))...UID.latest), options: .uidFlagsOnly) {
                if let uid = info.uid { flags[Int64(uid.value)] = (info.flags.contains(.seen), info.flags.contains(.flagged)) }
            }
        }
        return MailboxSnapshot(validity: Int64(selection.uidValidity.value), flags: flags)
    }
    public func headers(folder: Folder, uids: [Int64], validity: Int64) async throws -> [MailMessage] {
        guard !uids.isEmpty else { return [] }
        let selection = try await server.selectMailbox(folder.name)
        guard Int64(selection.uidValidity.value) == validity else { throw MailError.staleUID }
        let set = UIDSet(uids.compactMap { UInt32(exactly: $0).map(UID.init) })
        let infos = try await server.fetchMessageInfosBulk(using: set, options: [.envelope, .internalDate, .flags, .bodyStructure], headerFields: ["References"])
        return infos.compactMap { info in
            guard let uid = info.uid else { return nil }
            let messageID = info.messageId?.description ?? ""
            let root = info.references?.first?.description ?? info.inReplyTo?.description ?? messageID
            return MailMessage(accountID: account.id, folderID: folder.id, uid: Int64(uid.value), uidValidity: validity, sender: info.from ?? "", recipients: info.to.joined(separator: ", "), cc: info.cc.joined(separator: ", "), replyTo: info.replyTo.joined(separator: ", "), subject: info.subject ?? "", timestamp: (info.date ?? info.internalDate ?? Date()).timeIntervalSince1970, messageID: messageID, threadID: root, isRead: info.flags.contains(.seen), isStarred: info.flags.contains(.flagged), hasAttachments: info.parts.contains { $0.isAttachment })
        }
    }
    private func select(message: MailMessage, folder: Folder) async throws -> UID {
        guard let uid = UInt32(exactly: message.uid), uid > 0 else { throw MailError.staleUID }
        let selection = try await server.selectMailbox(folder.name)
        guard Int64(selection.uidValidity.value) == message.uidValidity else { throw MailError.staleUID }
        return UID(uid)
    }
    public func body(message: MailMessage, folder: Folder) async throws -> MessageBody {
        let uid = try await select(message: message, folder: folder)
        let parts = try await server.fetchStructure(uid)
        var text = ""; var html: String?; var attachments: [CachedAttachment] = []
        for var part in parts {
            try Task.checkCancellation()
            if part.isAttachment || part.contentId != nil {
                attachments.append(CachedAttachment(id: part.section.description, filename: part.filename ?? part.suggestedFilename, mimeType: part.contentType, size: part.size ?? 0, contentID: part.contentId))
            } else if part.contentType.lowercased().hasPrefix("text/plain") || part.contentType.lowercased().hasPrefix("text/html") {
                part.data = try await server.fetchPart(section: part.section, of: uid)
                if part.contentType.lowercased().hasPrefix("text/html") { html = (html ?? "") + (part.textContent ?? "") }
                else { text += part.textContent ?? "" }
            }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let html { text = HTMLText.extract(html) }
        return MessageBody(text: text, html: html, attachments: attachments)
    }
    public func attachment(message: MailMessage, folder: Folder, id: String) async throws -> Data {
        let uid = try await select(message: message, folder: folder)
        let parts = try await server.fetchStructure(uid)
        guard var part = parts.first(where: { $0.section.description == id }) else { throw MailError.operationConflict("The attachment is no longer available on the server.") }
        part.data = try await server.fetchPart(section: part.section, of: uid)
        guard let data = part.decodedData() else { throw MailError.operationConflict("The attachment could not be decoded.") }; return data
    }
    public func apply(operation: PendingOperation, folder: Folder) async throws {
        let selected = try await server.selectMailbox(folder.name)
        guard Int64(selected.uidValidity.value) == operation.uidValidity, let rawUID = UInt32(exactly: operation.uid) else { throw MailError.staleUID }
        let uid = UID(rawUID)
        guard try await server.fetchMessageInfo(for: uid, options: .uidFlagsOnly) != nil else { throw MailError.operationConflict("The message was removed from the server. Review the queued operation.") }
        switch try operation.action {
        case .read(let value): try await server.store(flags: [.seen], on: UIDSet(uid), operation: value ? .add : .remove)
        case .star(let value): try await server.store(flags: [.flagged], on: UIDSet(uid), operation: value ? .add : .remove)
        case .move(let destination):
            // Fallback is allowed only with targeted UID EXPUNGE (UIDPLUS).
            _ = try await server.move(messages: UIDSet(uid), to: destination, fallback: await server.supportsUIDPlus ? .copyStoreExpunge : .disabled)
        case .delete:
            guard await server.supportsUIDPlus else { throw MailError.operationConflict("This server does not support safe UID EXPUNGE. Permanent deletion is unavailable.") }
            try await server.store(flags: [.deleted], on: UIDSet(uid), operation: .add)
            try await server.expunge(messages: UIDSet(uid))
        case .snooze: break
        }
    }
    public func saveSentCopy(draft: Draft, folder: Folder) async throws {
        let email = try MIMECodec.email(draft: draft, account: account)
        try await server.selectMailbox(folder.name)
        if let messageID = email.messageID {
            let existing: [UID] = try await server.search(criteria: [.header("Message-ID", messageID.description)], sortCriteria: [])
            if try await containsExactMessageID(messageID, uids: existing) { return }
        }
        _ = try await server.append(email: email, to: folder.name, flags: [.seen], internalDate: Date())
        if let messageID = email.messageID {
            let stored: [UID] = try await server.search(criteria: [.header("Message-ID", messageID.description)], sortCriteria: [])
            guard try await containsExactMessageID(messageID, uids: stored) else {
                throw MailError.operationConflict("SMTP accepted this message, but its copy could not be confirmed in Sent. The pending copy is retained; do not send the message again.")
            }
        }
    }
    private func containsExactMessageID(_ id: MessageID, uids: [UID]) async throws -> Bool {
        guard !uids.isEmpty else { return false }
        let infos = try await server.fetchMessageInfosBulk(using: UIDSet(Array(uids.prefix(20))), options: [.envelope])
        return infos.contains { $0.messageId == id }
    }
    public func watchInbox() async throws -> IMAPIdleSession? {
        let capabilities = try await server.fetchCapabilities()
        guard capabilities.contains(.idle) else { return nil }
        return try await server.idle(on: "INBOX", configuration: .default)
    }
}
private extension MessagePart {
    var isAttachment: Bool { disposition?.lowercased() == "attachment" || filename != nil || (!contentType.lowercased().hasPrefix("text/") && contentId != nil) }
}
