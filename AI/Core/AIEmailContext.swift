import Foundation
import CryptoKit
public struct AIEmailContext: Sendable {
    public var messageID: String
    public var source: String
    public var hash: String
    public init(message: MailMessage, body: MessageBody) {
        messageID = message.id
        let text = body.text.isEmpty ? HTMLText.extract(body.html ?? "") : body.text
        source = "From: \(message.sender)\nTo: \(message.recipients)\nSubject: \(message.subject)\nDate: \(message.date.ISO8601Format())\n\n" + Self.cleaned(text)
        // Include full original data so editing quoted content or HTML invalidates cache too.
        hash = Self.digest([message.sender, message.recipients, message.cc, message.subject, String(message.timestamp), text, body.html ?? "", body.attachments.map(\.filename).joined(separator: "\n")].joined(separator: "\u{0}"))
    }
    public static func digest(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
    public static func cleaned(_ text: String) -> String {
        var lines: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "--" || trimmed == "-----Original Message-----" || trimmed == "-----Ursprüngliche Nachricht-----" { break }
            if trimmed.hasPrefix(">") { continue }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
