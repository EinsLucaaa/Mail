import Foundation

/// A sender's domain is a display hint, never proof of sender identity.
public enum SenderDomain {
    public static func address(_ sender: String) -> String? {
        guard !sender.contains(where: { $0.isNewline }) else { return nil }
        let value: String
        if let start = sender.lastIndex(of: "<"), let end = sender[start...].firstIndex(of: ">") {
            value = String(sender[sender.index(after: start)..<end])
        } else { value = sender.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard AddressParser.isValid(value) else { return nil }
        return value
    }
    public static func faviconURLs(_ sender: String) -> [URL] {
        guard let exact = faviconURL(sender), let host = exact.host else { return [] }
        guard let base = PublicSuffixRules.registrableDomain(host), base != host, let fallback = URL(string: "https://\(base)/favicon.ico") else { return [exact] }
        return [exact, fallback]
    }
    public static func faviconURL(_ sender: String) -> URL? {
        guard let address = address(sender), let domain = address.split(separator: "@").last?.lowercased(),
              domain.count <= 253, domain.contains("."),
              domain.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                  !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-" && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }), let suffix = domain.split(separator: ".").last,
              suffix.count >= 2, suffix.allSatisfy({ $0.isLetter }),
              !["localhost", "local", "internal", "test", "invalid", "example", "onion", "home", "lan"].contains(String(suffix)) else { return nil }
        // Do not guess the registrable/base domain: co.uk and other public suffixes
        // make naive last-two-label extraction incorrect. Use the exact mail domain.
        return URL(string: "https://\(domain)/favicon.ico")
    }
}
