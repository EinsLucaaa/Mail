import Foundation
public struct SearchQuery: Equatable, Sendable {
    public var terms: [String] = []
    public var filters: [String: String] = [:]
    public init(_ input: String) {
        let pattern = #"(?:[^\s\"]*\"[^\"]*\"[^\s]*|[^\s]+)"#
        let matches = (try? NSRegularExpression(pattern: pattern))?.matches(in: input, range: NSRange(input.startIndex..., in: input)) ?? []
        for match in matches {
            guard let range = Range(match.range, in: input) else { continue }
            let token = String(input[range]).replacingOccurrences(of: "\"", with: "")
            if let colon = token.firstIndex(of: ":") {
                let key = String(token[..<colon]).lowercased(); let value = String(token[token.index(after: colon)...])
                if ["from", "to", "subject", "after", "before", "has", "is", "account", "all"].contains(key) { filters[key == "is" ? "is:\(value)" : key] = value; continue }
            }
            terms.append(token)
        }
    }
    public var ftsExpression: String { terms.filter { !$0.isEmpty }.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"*" }.joined(separator: " AND ") }
    public static func date(_ value: String) -> Double? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        return f.date(from: value)?.timeIntervalSince1970
    }
}
