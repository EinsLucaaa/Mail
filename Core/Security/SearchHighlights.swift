import Foundation

public enum SearchHighlights {
    public static func terms(for query: String) -> [String] {
        let parsed = SearchQuery(String(query.prefix(2000)))
        let values = parsed.terms + ["from", "to", "subject"].compactMap { parsed.filters[$0] }
        return Array(Set(values.filter { !$0.isEmpty && $0.count <= 100 })).sorted().prefix(8).map { $0 }
    }
    public static func ranges(in text: String, query: String) -> [NSRange] { ranges(in: text, terms: terms(for: query)) }
    private static func ranges(in text: String, terms: [String]) -> [NSRange] {
        let source = text as NSString
        var matches: [NSRange] = []
        for term in terms {
            var position = 0
            while position < source.length && matches.count < 500 {
                let found = source.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: position, length: source.length - position))
                guard found.location != NSNotFound, found.length > 0 else { break }
                matches.append(found); position = NSMaxRange(found)
            }
        }
        var merged: [NSRange] = []
        for match in matches.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, match.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSRange(location: last.location, length: max(NSMaxRange(last), NSMaxRange(match)) - last.location)
            } else { merged.append(match) }
        }
        return merged
    }
    /// Wrap only literal text-node matches. Tags, attributes, comments, raw-text
    /// elements and entities remain byte-for-byte intact; no script is injected.
    public static func html(_ source: String, query: String) -> String {
        let words = terms(for: query)
        guard !words.isEmpty, source.utf8.count <= 2_000_000,
              let tags = try? NSRegularExpression(pattern: #"(?s)<!--.*?-->|<!\[CDATA\[.*?\]\]>|<(?:\"[^\"]*\"|'[^']*'|[^'\">])*>"#),
              let names = try? NSRegularExpression(pattern: #"^<\s*(/?)\s*([A-Za-z][A-Za-z0-9]*)"#),
              let entities = try? NSRegularExpression(pattern: #"&(?:#[0-9]+|#x[0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);"#) else { return source }
        let text = source as NSString
        var output = ""; var position = 0; var rawElement: String?
        func marked(_ value: String) -> String {
            guard rawElement == nil, !value.contains("<"), !value.contains(">") else { return value }
            let string = value as NSString
            let protected = entities.matches(in: value, range: NSRange(location: 0, length: string.length)).map(\.range)
            let hits = ranges(in: value, terms: words).filter { hit in !protected.contains { NSIntersectionRange($0, hit).length > 0 } }
            var result = ""; var offset = 0
            for hit in hits {
                result += string.substring(with: NSRange(location: offset, length: hit.location - offset))
                result += "<mark data-mail-search=\"hit\" style=\"background-color:Mark;color:MarkText\">" + string.substring(with: hit) + "</mark>"
                offset = NSMaxRange(hit)
            }
            result += string.substring(from: offset); return result
        }
        for match in tags.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            output += marked(text.substring(with: NSRange(location: position, length: match.range.location - position)))
            let tag = text.substring(with: match.range); output += tag
            if let nameMatch = names.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)) {
                let name = (tag as NSString).substring(with: nameMatch.range(at: 2)).lowercased()
                let closing = nameMatch.range(at: 1).length > 0
                if rawElement == name && closing { rawElement = nil }
                else if rawElement == nil && !closing && ["script", "style", "title", "textarea", "head"].contains(name) { rawElement = name }
            }
            position = NSMaxRange(match.range)
        }
        output += marked(text.substring(from: position)); return output
    }
}
