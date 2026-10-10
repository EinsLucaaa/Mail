import Foundation
import GRDB

public enum TransportSecurity: String, Codable, CaseIterable, Sendable {
    case implicitTLS, startTLS
    public var label: String { self == .implicitTLS ? "TLS" : "STARTTLS" }
}
public enum AuthenticationMethod: String, Codable, CaseIterable, Sendable { case password, googleOAuth, microsoftOAuth }
public struct Account: Codable, FetchableRecord, PersistableRecord, Identifiable, Hashable, Sendable {
    public static let databaseTableName = "accounts"
    public var id: String
    public var name: String
    public var email: String
    public var username: String
    public var imapHost: String
    public var imapPort: Int
    public var imapSecurity: TransportSecurity
    public var smtpHost: String
    public var smtpPort: Int
    public var smtpSecurity: TransportSecurity
    public var authentication: AuthenticationMethod
    public var notifications: Bool
    public var saveSentCopy: Bool
    public init(id: String = UUID().uuidString, name: String = "", email: String = "", username: String = "", imapHost: String = "", imapPort: Int = 993, imapSecurity: TransportSecurity = .implicitTLS, smtpHost: String = "", smtpPort: Int = 587, smtpSecurity: TransportSecurity = .startTLS, authentication: AuthenticationMethod = .password, notifications: Bool = true, saveSentCopy: Bool = true) {
        self.id = id; self.name = name; self.email = email; self.username = username
        self.imapHost = imapHost; self.imapPort = imapPort; self.imapSecurity = imapSecurity
        self.smtpHost = smtpHost; self.smtpPort = smtpPort; self.smtpSecurity = smtpSecurity
        self.authentication = authentication; self.notifications = notifications; self.saveSentCopy = saveSentCopy
    }
    public func validate() throws {
        guard AddressParser.isValid(email), !username.isEmpty,
              Self.validHost(imapHost), Self.validHost(smtpHost),
              (1...65535).contains(imapPort), (1...65535).contains(smtpPort),
              !name.contains(where: { $0.isNewline }) else { throw MailError.invalidAccount }
    }
    private static func validHost(_ host: String) -> Bool {
        !host.isEmpty && !host.contains(where: { $0.isWhitespace || $0.isNewline }) && !host.contains("/")
    }
}
public enum FolderRole: String, Codable, CaseIterable, Sendable { case inbox, sent, drafts, archive, junk, trash, other }
public struct Folder: Codable, FetchableRecord, PersistableRecord, Identifiable, Hashable, Sendable {
    public static let databaseTableName = "folders"
    public var id: String
    public var accountID: String
    public var name: String
    public var delimiter: String?
    public var role: FolderRole
    public var uidValidity: Int64
    public var lastSync: Double?
    public init(accountID: String, name: String, delimiter: String? = nil, role: FolderRole = .other, uidValidity: Int64 = 0, lastSync: Double? = nil) {
        self.id = accountID + ":" + name; self.accountID = accountID; self.name = name; self.delimiter = delimiter; self.role = role; self.uidValidity = uidValidity; self.lastSync = lastSync
    }
    public var displayName: String { name.components(separatedBy: delimiter ?? "/").last ?? name }
}
public struct MailMessage: Codable, FetchableRecord, PersistableRecord, Identifiable, Hashable, Sendable {
    public static let databaseTableName = "messages"
    public var id: String
    public var accountID: String
    public var folderID: String
    public var uid: Int64
    public var uidValidity: Int64
    public var sender: String
    public var recipients: String
    public var cc: String
    public var replyTo: String
    public var subject: String
    public var timestamp: Double
    public var messageID: String
    public var threadID: String
    public var preview: String
    public var isRead: Bool
    public var isStarred: Bool
    public var hasAttachments: Bool
    public var hidden: Bool
    public var snoozedUntil: Double?
    public init(accountID: String, folderID: String, uid: Int64, uidValidity: Int64, sender: String, recipients: String = "", cc: String = "", replyTo: String = "", subject: String, timestamp: Double = Date().timeIntervalSince1970, messageID: String = "", threadID: String = "", preview: String = "", isRead: Bool = false, isStarred: Bool = false, hasAttachments: Bool = false, hidden: Bool = false, snoozedUntil: Double? = nil) {
        self.id = "\(folderID):\(uidValidity):\(uid)"; self.accountID = accountID; self.folderID = folderID; self.uid = uid; self.uidValidity = uidValidity; self.sender = sender; self.recipients = recipients; self.cc = cc; self.replyTo = replyTo; self.subject = subject; self.timestamp = timestamp; self.messageID = messageID; self.threadID = threadID.isEmpty ? messageID : threadID; self.preview = preview; self.isRead = isRead; self.isStarred = isStarred; self.hasAttachments = hasAttachments; self.hidden = hidden; self.snoozedUntil = snoozedUntil
    }
    public var date: Date { Date(timeIntervalSince1970: timestamp) }
}
public struct CachedAttachment: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var filename: String
    public var mimeType: String
    public var size: Int
    public var contentID: String?
    public var data: Data?
    public init(id: String = UUID().uuidString, filename: String, mimeType: String, size: Int, contentID: String? = nil, data: Data? = nil) { self.id = id; self.filename = filename; self.mimeType = mimeType; self.size = size; self.contentID = contentID; self.data = data }
}
public struct MessageBody: Codable, Sendable {
    public var text: String
    public var html: String?
    public var attachments: [CachedAttachment]
    public init(text: String = "", html: String? = nil, attachments: [CachedAttachment] = []) { self.text = text; self.html = html; self.attachments = attachments }
}
public enum MessageAction: Codable, Equatable, Sendable {
    case read(Bool), star(Bool), move(String), delete, snooze(Double?)
}
public struct PendingOperation: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    public static let databaseTableName = "operations"
    public var id: String
    public var messageID: String
    public var accountID: String
    public var folderID: String
    public var uid: Int64
    public var uidValidity: Int64
    public var payload: Data
    public var created: Double
    public var error: String?
    public var blocked: Bool
    public var action: MessageAction { get throws { try JSONDecoder().decode(MessageAction.self, from: payload) } }
    public init(message: MailMessage, action: MessageAction) throws {
        id = UUID().uuidString; messageID = message.id; accountID = message.accountID; folderID = message.folderID; uid = message.uid; uidValidity = message.uidValidity; payload = try JSONEncoder().encode(action); created = Date().timeIntervalSince1970; error = nil; blocked = false
    }
}
public struct Draft: Codable, Identifiable, Hashable, Sendable {
    public var id: String = UUID().uuidString
    public var accountID: String = ""
    public var to: String = ""
    public var cc: String = ""
    public var bcc: String = ""
    public var replyTo: String = ""
    public var subject: String = ""
    public var text: String = ""
    public var html: String? = nil
    public var rtf: Data? = nil
    public var attachments: [CachedAttachment] = []
    public var quoteSourceID: String? = nil
    public var quoteMode: String? = nil
    public var inReplyTo: String? = nil
    public var references: String? = nil
    public var status: String = "draft"
    public var updated: Double = Date().timeIntervalSince1970
    public init(accountID: String = "") { self.accountID = accountID }
}
public struct Signature: Codable, Identifiable, Hashable, Sendable {
    public var id: String = UUID().uuidString
    public var accountID: String
    public var name: String
    public var text: String
    public var profile: SignatureProfile? = nil
    public init(accountID: String, name: String, text: String) { self.accountID = accountID; self.name = name; self.text = text }
}
public enum MailScope: Hashable, Sendable { case allInboxes, unread, starred, snoozed, role(FolderRole), folder(String), account(String) }
public enum MailError: LocalizedError, Sendable {
    case invalidAccount, missingCredential, invalidRecipients, noAccount, staleUID, missingFolder, smtpUncertain, operationConflict(String)
    public var errorDescription: String? {
        switch self {
        case .invalidAccount: "Enter a valid email address, username, hostnames, and ports between 1 and 65535."
        case .missingCredential: "The credential is missing from Keychain. Edit this account to sign in again."
        case .invalidRecipients: "Enter valid recipient addresses separated by commas."
        case .noAccount: "Add an email account before sending."
        case .staleUID: "This mailbox changed its UID validity. The queued change was preserved for review."
        case .missingFolder: "This account has no matching destination folder. Choose a folder using Move."
        case .smtpUncertain: "The connection ended without a confirmed SMTP acceptance. Delivery is uncertain; check Sent before retrying."
        case .operationConflict(let reason): reason
        }
    }
}

public struct SentCopyOperation: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    public static let databaseTableName = "sentCopies"
    public var id: String
    public var accountID: String
    public var payload: Data
    public var error: String?
    public var blocked: Bool
    public var draft: Draft { get throws { try JSONDecoder().decode(Draft.self, from: payload) } }
    public init(draft: Draft) throws { id = draft.id; accountID = draft.accountID; payload = try JSONEncoder().encode(draft); error = nil; blocked = false }
}
