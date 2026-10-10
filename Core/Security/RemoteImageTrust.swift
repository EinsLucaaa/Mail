import Foundation

/// User-controlled rules for registrable sender domains. Public/private suffix
/// boundaries prevent trusting unrelated tenants or suffix-wide domains.
public struct RemoteImageTrust: Sendable, Equatable {
    public private(set) var domains: Set<String>
    public init(serialized: String = "[]") {
        let values = (try? JSONDecoder().decode([String].self, from: Data(serialized.utf8))) ?? []
        domains = Set(values.compactMap(Self.validatedDomain))
    }
    public var serialized: String {
        guard let data = try? JSONEncoder().encode(domains.sorted()) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
    public static func domain(for sender: String) -> String? {
        guard let host = SenderDomain.faviconURL(sender)?.host else { return nil }
        return PublicSuffixRules.registrableDomain(host)
    }
    public func allows(sender: String) -> Bool {
        guard let domain = Self.domain(for: sender) else { return false }
        return domains.contains(domain)
    }
    @discardableResult public mutating func trust(sender: String) -> Bool {
        guard let domain = Self.domain(for: sender) else { return false }
        domains.insert(domain); return true
    }
    public mutating func revoke(_ domain: String) { domains.remove(domain.lowercased()) }
    private static func validatedDomain(_ value: String) -> String? {
        let candidate = value.lowercased()
        guard SenderDomain.faviconURL("mail@" + candidate)?.host == candidate,
              PublicSuffixRules.registrableDomain(candidate) == candidate else { return nil }
        return candidate
    }
}
