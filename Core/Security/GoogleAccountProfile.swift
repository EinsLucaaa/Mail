import Foundation

public struct GoogleAccountProfile: Decodable, Sendable {
    public let email: String?
    public let email_verified: Bool?
    public let picture: String?
    public func pictureURL(for accountEmail: String) -> URL? {
        guard email_verified == true, email?.caseInsensitiveCompare(accountEmail) == .orderedSame,
              let picture, let url = URL(string: picture), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), host.hasSuffix(".googleusercontent.com") else { return nil }
        return url
    }
}
