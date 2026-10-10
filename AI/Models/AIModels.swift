import Foundation
import FoundationModels

@Generable public enum EmailCategory: String, Codable, CaseIterable, Sendable {
    case personal, work, finance, shopping, notifications, newsletters, other
}
@Generable public struct EmailSummary: Codable, Sendable {
    @Guide(description: "Concise factual summary in the source email's language") public var summary: String
    @Guide(description: "Important facts explicitly present in the source", .count(0...5)) public var important: [String]
    public init(summary: String, important: [String]) { self.summary = summary; self.important = important }
    public func validated() throws -> Self {
        guard !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, summary.count <= 2500, important.count <= 5, important.allSatisfy({ $0.count <= 700 }) else { throw AIError.invalidOutput }; return self
    }
}
@Generable public struct ExtractedTask: Codable, Sendable {
    public var action: String
    @Guide(description: "Exact supporting quote from the original email. Never invent a quote.") public var evidence: String
    @Guide(description: "Deadline exactly as stated, or nil when absent. Never infer a calendar date.") public var deadline: String?
    public init(action: String, evidence: String, deadline: String? = nil) { self.action = action; self.evidence = evidence; self.deadline = deadline }
}
@Generable public struct EmailAnalysis: Codable, Sendable {
    public var requiresReply: Bool
    @Guide(description: "Importance from 1 (low) to 3 (high)", .range(1...3)) public var importance: Int
    public var category: EmailCategory
    @Guide(description: "Explicit action items with supporting source quotes", .count(0...5)) public var tasks: [ExtractedTask]
    @Guide(description: "Questions asked by the sender", .count(0...5)) public var questions: [String]
    @Guide(description: "Possible next steps, never commitments", .count(0...5)) public var nextSteps: [String]
    public init(requiresReply: Bool, importance: Int, category: EmailCategory, tasks: [ExtractedTask] = [], questions: [String] = [], nextSteps: [String] = []) { self.requiresReply = requiresReply; self.importance = importance; self.category = category; self.tasks = tasks; self.questions = questions; self.nextSteps = nextSteps }
    public func validated(source: String) throws -> Self {
        guard (1...3).contains(importance), tasks.count <= 5, questions.count <= 5, nextSteps.count <= 5,
              questions.allSatisfy({ $0.count <= 700 }), nextSteps.allSatisfy({ $0.count <= 700 }) else { throw AIError.invalidOutput }
        var result = self
        result.tasks = tasks.filter { task in
            !task.action.isEmpty && task.action.count <= 700 && !task.evidence.isEmpty && source.contains(task.evidence) && (task.deadline.map { !$0.isEmpty && source.contains($0) } ?? true)
        }
        return result
    }
}
@Generable public struct SuggestedReplies: Codable, Sendable {
    @Guide(description: "Brief neutral acknowledgment. No promises, future actions or invented answers.") public var short: String
    @Guide(description: "Warm neutral acknowledgment or clarification question. No promises or invented answers.") public var friendly: String
    @Guide(description: "Professional neutral acknowledgment or clarification question. No commitments, future actions or invented answers.") public var professional: String
    public init(short: String, friendly: String, professional: String) { self.short = short; self.friendly = friendly; self.professional = professional }
    public func validated() throws -> Self {
        let promise = #"(?i)\b(?:(?:i|we)\s+(?:will|shall|promise|commit)|(?:i|we)['’]ll|(?:ich|wir)\s+(?:werde|werden|verspreche|versprechen)|je\s+vais|nous\s+allons)\b"#
        guard [short, friendly, professional].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 5000 && $0.range(of: promise, options: .regularExpression) == nil }) else { throw AIError.invalidOutput }; return self
    }
}
public enum WritingAction: String, CaseIterable, Identifiable, Sendable {
    case improve = "Improve Writing", grammar = "Fix Grammar", professional = "Make Professional", friendly = "Make Friendly", shorter = "Make Shorter", longer = "Make Longer", simplify = "Simplify", translate = "Translate", subject = "Generate Subject"
    public var id: String { rawValue }
}
@Generable public struct SearchIntent: Codable, Sendable {
    @Guide(description: "Sender name or address specified by the user. For from Microsoft return Microsoft. Empty string only when no sender is requested.") public var sender: String
    @Guide(description: "Recipient name or address specified by the user, or nil when absent") public var recipient: String?
    @Guide(description: "Subject constraint explicitly requested by the user, or nil when absent") public var subject: String?
    @Guide(description: "Only words about email CONTENT (invoice, project). Exclude email, find, unread, starred, sender names, dates and other filter words. Empty array when no content topic is specified", .count(0...6)) public var keywords: [String]
    @Guide(description: "True only when the user requests unread messages") public var unreadOnly: Bool
    @Guide(description: "True only when the user requests starred messages") public var starredOnly: Bool
    @Guide(description: "True only when attachments are requested") public var hasAttachments: Bool
    @Guide(description: "True only when PDF attachments are requested") public var pdfOnly: Bool
    @Guide(description: "True only when the user requests messages needing a reply") public var requiresReply: Bool
    @Guide(description: "Inclusive start date, yyyy-MM-dd. Nil if user mentions no date or period.") public var after: String?
    @Guide(description: "Exclusive end date, yyyy-MM-dd. Nil if user mentions no date or period.") public var before: String?
    @Guide(description: "Account constraint only if user explicitly says an account, such as in my Work account. from Microsoft is a sender, not an account. Otherwise nil.") public var account: String?
    public init(sender: String? = nil, recipient: String? = nil, subject: String? = nil, keywords: [String] = [], unreadOnly: Bool = false, starredOnly: Bool = false, hasAttachments: Bool = false, pdfOnly: Bool = false, requiresReply: Bool = false, after: String? = nil, before: String? = nil, account: String? = nil) {
        self.sender = sender ?? ""; self.recipient = recipient; self.subject = subject; self.keywords = keywords; self.unreadOnly = unreadOnly; self.starredOnly = starredOnly; self.hasAttachments = hasAttachments; self.pdfOnly = pdfOnly; self.requiresReply = requiresReply; self.after = after; self.before = before; self.account = account
    }
    public func query() throws -> String {
        func checked(_ value: String) throws -> String {
            guard value.count <= 200, !value.contains(where: { $0.isNewline || $0 == ":" || $0 == "\"" || $0.isASCII && $0.asciiValue.map({ $0 < 32 }) == true }) else { throw AIError.invalidArguments }; return "\"\(value)\""
        }
        guard keywords.count <= 6 else { throw AIError.invalidArguments }
        var terms = try keywords.filter { !$0.isEmpty }.map(checked)
        for (key, value) in [("from", sender), ("to", recipient), ("subject", subject), ("account", account)] {
            if let value, !value.isEmpty { terms.append(key + ":" + (try checked(value))) }
        }
        for (key, value) in [("after", after), ("before", before)] {
            if let value { guard value.count == 10, value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil, SearchQuery.date(value) != nil else { throw AIError.invalidArguments }; terms.append("\(key):\(value)") }
        }
        if let after, let before, after >= before { throw AIError.invalidArguments }
        if unreadOnly { terms.append("is:unread") }; if starredOnly { terms.append("is:starred") }
        if pdfOnly { terms.append("has:pdf") } else if hasAttachments { terms.append("has:attachment") }
        if requiresReply { terms.append("is:needsreply") }
        // all:mail is a harmless recognized filter ensuring a global query even with no constraints.
        return terms.isEmpty ? "all:mail" : terms.joined(separator: " ")
    }
}
