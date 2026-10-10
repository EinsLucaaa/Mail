import Foundation

public struct SignatureProfile: Codable, Hashable, Sendable {
    public var style: String = "professional"
    public var fullName: String = ""
    public var title: String = ""
    public var company: String = ""
    public var phone: String = ""
    public var email: String = ""
    public var website: String = ""
    public var linkedIn: String = ""
    public var address: String = ""
    public var closing: String = ""
    public var imagePNG: Data? = nil
    public init() {}
    public var text: String {
        [closing, fullName, [title, company].filter { !$0.isEmpty }.joined(separator: " · "), phone, email, website, linkedIn, address]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
    }
    public static func safeLink(_ value: String) -> URL? {
        guard !value.contains(where: { $0.isWhitespace || $0.isNewline }), !value.isEmpty,
              let url = URL(string: value.contains(":") ? value : "https://" + value),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}
