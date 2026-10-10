import Foundation

/// Offline snapshot of publicsuffix.org's MPL-2.0 Public Suffix List.
/// Includes private suffixes so tenants (for example *.github.io) stay separate.
enum PublicSuffixRules {
    private struct Rules: Sendable { var exact: Set<String> = []; var wildcard: Set<String> = []; var exceptions: Set<String> = [] }
    private static let rules: Rules = {
        guard let url = Bundle.module.url(forResource: "public_suffix_list", withExtension: "dat"), let text = try? String(contentsOf: url, encoding: .utf8) else { return Rules() }
        var rules = Rules()
        for line in text.split(whereSeparator: \.isNewline) {
            let value = String(line).trimmingCharacters(in: .whitespaces).lowercased()
            if value.isEmpty || value.hasPrefix("//") { continue }
            if value.hasPrefix("!") { rules.exceptions.insert(String(value.dropFirst())) }
            else if value.hasPrefix("*.") { rules.wildcard.insert(String(value.dropFirst(2))) }
            else { rules.exact.insert(value) }
        }
        return rules
    }()
    static func registrableDomain(_ domain: String) -> String? {
        guard !rules.exact.isEmpty else { return nil }
        let labels = domain.split(separator: ".").map(String.init)
        var suffixCount = 1
        for index in labels.indices {
            let suffix = labels[index...].joined(separator: ".")
            if rules.exceptions.contains(suffix) { suffixCount = labels.count - index - 1; break }
            if rules.exact.contains(suffix) { suffixCount = max(suffixCount, labels.count - index) }
            if index > 0 && rules.wildcard.contains(suffix) { suffixCount = max(suffixCount, labels.count - index + 1) }
        }
        guard labels.count > suffixCount else { return nil }
        return labels.suffix(suffixCount + 1).joined(separator: ".")
    }
}
