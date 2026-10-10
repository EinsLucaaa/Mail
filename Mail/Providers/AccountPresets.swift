import Foundation
public enum AccountPresets {
    public static func configure(_ account: Account) -> Account {
        var a = account
        let domain = a.email.lowercased().split(separator: "@").last.map(String.init) ?? ""
        let pair: (String, String)? = switch domain {
        case "gmail.com", "googlemail.com": ("imap.gmail.com", "smtp.gmail.com")
        case "outlook.com", "hotmail.com", "live.com": ("outlook.office365.com", "smtp.office365.com")
        case "icloud.com", "me.com", "mac.com": ("imap.mail.me.com", "smtp.mail.me.com")
        case "gmx.de", "gmx.net", "gmx.com": ("imap.gmx.net", "mail.gmx.net")
        case "web.de": ("imap.web.de", "smtp.web.de")
        case "ionos.de", "ionos.com": ("imap.ionos.de", "smtp.ionos.de")
        default: nil
        }
        a.username = a.email
        if let pair { a.imapHost = pair.0; a.smtpHost = pair.1 }; a.saveSentCopy = a.imapHost != "imap.gmail.com"
        a.imapPort = 993; a.imapSecurity = .implicitTLS; a.smtpPort = 587; a.smtpSecurity = .startTLS
        return a
    }
    public static func applyProvider(_ provider: String, to account: Account) -> Account {
        var a = account
        switch provider {
        case "Google / Workspace": a.imapHost = "imap.gmail.com"; a.smtpHost = "smtp.gmail.com"
        case "Microsoft 365 / Outlook": a.imapHost = "outlook.office365.com"; a.smtpHost = "smtp.office365.com"
        case "IONOS": a.imapHost = "imap.ionos.de"; a.smtpHost = "smtp.ionos.de"
        default: return configure(a)
        }
        a.username = a.email; a.saveSentCopy = a.imapHost != "imap.gmail.com"; return a
    }
}
public enum AddressParser {
    public static func isValid(_ address: String) -> Bool {
        address.range(of: #"^[^\s<>@,;\r\n]+@[^\s<>@,;\r\n]+\.[^\s<>@,;\r\n]+$"#, options: .regularExpression) != nil
    }
    public static func addresses(_ input: String) throws -> [String] {
        guard !input.contains(where: { $0.isNewline }) else { throw MailError.invalidRecipients }
        if input.trimmingCharacters(in: .whitespaces).isEmpty { return [] }
        // Commas inside a quoted display name are protected.
        var tokens: [String] = []; var current = ""; var quoted = false
        for character in input {
            if character == "\"" { quoted.toggle() }
            if (character == "," || character == ";") && !quoted { tokens.append(current); current = "" }
            else { current.append(character) }
        }
        tokens.append(current)
        return try tokens.map { token in
            let trimmed = token.trimmingCharacters(in: .whitespaces)
            let address: String
            if let left = trimmed.firstIndex(of: "<"), let right = trimmed.lastIndex(of: ">"), left < right { address = String(trimmed[trimmed.index(after: left)..<right]) }
            else { address = trimmed }
            guard isValid(address) else { throw MailError.invalidRecipients }; return address
        }
    }
}
