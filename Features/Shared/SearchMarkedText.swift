import SwiftUI
#if os(macOS)
import AppKit
#endif
import MailCore

struct SearchMarkedText: View {
    let value: String
    let query: String
    var body: some View { Text(highlighted) }
    private var highlighted: AttributedString {
        var result = AttributedString(value)
        for range in SearchHighlights.ranges(in: value, query: query) {
            guard let stringRange = Range(range, in: value),
                  let start = AttributedString.Index(stringRange.lowerBound, within: result),
                  let end = AttributedString.Index(stringRange.upperBound, within: result) else { continue }
            #if os(macOS)
            result[start..<end].backgroundColor = Color(nsColor: .selectedTextBackgroundColor)
            result[start..<end].foregroundColor = Color(nsColor: .selectedTextColor)
            #else
            result[start..<end].backgroundColor = .accentColor.opacity(0.3)
            result[start..<end].foregroundColor = .primary
            #endif
        }
        return result
    }
}
