import Foundation
import SwiftMail
public enum MIMECodec {
    public static func parse(_ data: Data) throws -> MessageBody {
        let message = try EMLParser.parse(data)
        let parts = message.attachments + message.cids.filter { cid in !message.attachments.contains { $0.section == cid.section } }
        return MessageBody(text: message.textBody ?? message.htmlBody.map(HTMLText.extract) ?? "", html: message.htmlBody, attachments: parts.map { part in
            let data = part.decodedData()
            return CachedAttachment(id: part.section.description, filename: part.filename ?? part.suggestedFilename, mimeType: part.contentType, size: data?.count ?? part.size ?? 0, contentID: part.contentId, data: data)
        })
    }
    public static func email(draft: Draft, account: Account) throws -> Email {
        let to = try AddressParser.addresses(draft.to); let cc = try AddressParser.addresses(draft.cc); let bcc = try AddressParser.addresses(draft.bcc)
        guard !to.isEmpty || !cc.isEmpty || !bcc.isEmpty else { throw MailError.invalidRecipients }
        guard !draft.subject.contains(where: { $0.isNewline }) else { throw MailError.invalidRecipients }
        var email = Email(sender: EmailAddress(name: account.name, address: account.email), recipients: to.map { EmailAddress(address: $0) }, ccRecipients: cc.map { EmailAddress(address: $0) }, bccRecipients: bcc.map { EmailAddress(address: $0) }, subject: draft.subject, textBody: draft.text, htmlBody: draft.html, attachments: try draft.attachments.map { attachment in
            guard let data = attachment.data else { throw MailError.operationConflict("An attachment is unavailable. Remove it or attach it again.") }
            return Attachment(filename: attachment.filename, mimeType: attachment.mimeType, data: data, contentID: attachment.contentID, isInline: attachment.contentID != nil)
        })
        let domain = account.email.split(separator: "@").last.map(String.init) ?? "localhost"
        email.messageID = MessageID(localPart: draft.id, domain: domain)
        var headers: [String: String] = [:]
        if let reply = draft.inReplyTo, !reply.contains(where: { $0.isNewline }) { headers["In-Reply-To"] = reply }
        if let references = draft.references, !references.contains(where: { $0.isNewline }) { headers["References"] = references }
        if !draft.replyTo.isEmpty { headers["Reply-To"] = try AddressParser.addresses(draft.replyTo).joined(separator: ", ") }
        email.additionalHeaders = headers
        return email
    }
    public static func serialize(draft: Draft, account: Account) throws -> Data {
        let email = try email(draft: draft, account: account)
        return Data(email.constructContent().utf8)
    }
}
